import StressCore
import SwiftUI

/// "How do you feel?" in one tap. The choice is saved on the way out, so a
/// wrong tap can still be taken back.
struct FeelView: View {
    @Environment(StressViewModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var picked: Mood?
    @State private var pickedAt = Date.now

    /// Only a reading from the last 4 hours describes "right now".
    private var freshScore: StressScore? {
        guard model.phase == .ready, let score = model.current,
              ReadingFreshness(readingDate: score.date, now: model.demoClock ?? .now) == .fresh else { return nil }
        return score
    }

    var body: some View {
        let theme = Theme.plain
        DetailPage(theme: theme) {
            VStack(spacing: 6) {
                Headline(title: tr("How do you feel?"), detail: picked == nil ? tr("Pick the face that fits") : tr("Logged"), theme: theme)
                    .padding(.bottom, 24)
                ForEach(Array(Mood.allCases.reversed())) { mood in
                    row(mood, theme: theme)
                }
                Group {
                    if picked == nil {
                        TextLink(title: tr("See my past moods"), theme: theme) { router.open(.feelings) }
                    } else {
                        MainButton(title: tr("Undo"), theme: theme) {
                            withAnimation(.snappy) { picked = nil }
                        }
                    }
                }
                .padding(.top, 20)
            }
        }
        .onDisappear(perform: save)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { save() }
        }
    }

    private func row(_ mood: Mood, theme: Theme) -> some View {
        let isPicked = picked == mood
        return Button {
            pickedAt = .now
            withAnimation(.snappy) { picked = mood }
            Haptics.success()
        } label: {
            HStack(spacing: 20) {
                Buddy(mood: BuddyMood(mood), isLively: isPicked)
                    .frame(width: 72, height: 72)
                    .scaleEffect(isPicked ? 1.12 : 1)
                Text(mood.title).font(.title2.weight(.heavy)).foregroundStyle(theme.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
            .frame(minHeight: 92)
            .background(isPicked ? theme.line : .clear, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .contentShape(Rectangle())
            .opacity(picked == nil || isPicked ? 1 : 0.35)
        }
        .buttonStyle(Press())
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private func save() {
        guard let picked else { return }
        self.picked = nil
        WellbeingLog.shared.log(picked, stress: freshScore?.value, at: pickedAt)
    }
}

/// Whether the estimate matches how you feel: the question it has to earn
/// trust on. Then the last check-ins.
struct FeelingsView: View {
    var body: some View {
        let theme = Theme.plain
        let insight = WellbeingLog.shared.insight()
        let recent = WellbeingLog.shared.record.moods.suffix(20).reversed()
        DetailPage(theme: theme) {
            VStack(spacing: 0) {
                Headline(title: title(insight), detail: detail(insight), theme: theme).padding(.bottom, 24)
                if insight.isReady {
                    ForEach(insight.rows, id: \.mood) { row in
                        HStack(spacing: 14) {
                            Buddy(mood: BuddyMood(row.mood)).frame(width: 48, height: 48)
                            Text(row.mood.title).font(.body.weight(.bold)).foregroundStyle(theme.ink)
                            Spacer(minLength: 8)
                            Text(tr("Average %@ out of 100, logged %@×", "\(Int(row.averageStress.rounded()))", "\(row.count)"))
                                .font(.callout)
                                .foregroundStyle(theme.sub)
                        }
                        .padding(.vertical, 8)
                        .accessibilityElement(children: .combine)
                    }
                    RowLine(theme: theme).padding(.vertical, 12)
                }
                ForEach(Array(recent)) { entry in
                    FactRow(
                        title: entry.mood.title,
                        value: entry.date.formatted(.dateTime.month().day().hour().minute().locale(L10n.locale)),
                        theme: theme
                    )
                }
            }
        }
    }

    private func title(_ insight: MoodStressInsight) -> String {
        guard insight.isReady else { return tr("Tell me a few more times") }
        switch insight.tracksFeeling {
        case true?: return tr("I usually read you right")
        case false?: return tr("I don’t get you yet")
        case nil: return tr("Tell me a few more times")
        }
    }

    private func detail(_ insight: MoodStressInsight) -> String {
        guard insight.isReady else {
            return tr("Log your mood %@ times and I can tell you how well I read you. So far: %@.",
                      "\(MoodStressInsight.minimumCheckIns)", "\(insight.scoredCheckIns)")
        }
        switch insight.tracksFeeling {
        case true?: return tr("When you feel bad, my stress score is clearly higher")
        case false?: return tr("My score is about the same whether you feel good or bad. Sleep, coffee, and exercise affect it too.")
        case nil: return tr("Log both good and bad moments so I can compare")
        }
    }
}
