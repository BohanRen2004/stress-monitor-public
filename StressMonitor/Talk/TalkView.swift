import StressCore
import SwiftUI

/// "Tell me how you are": say it in your own words, and the character looks at
/// how your body compares with usual.
struct TalkView: View {
    @Environment(StressViewModel.self) private var stress
    @Environment(TodayViewModel.self) private var today
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var talk = TalkModel()
    @State private var draft = ""
    @State private var status = TalkEngine.status
    @FocusState private var isTyping: Bool

    private var freshScore: StressScore? {
        guard stress.phase == .ready, let score = stress.current,
              ReadingFreshness(readingDate: score.date, now: stress.demoClock ?? .now) == .fresh else { return nil }
        return score
    }

    private var mood: BuddyMood { freshScore.map { BuddyMood($0.level) } ?? .unsure }
    private var theme: Theme { freshScore.map { .level($0.level) } ?? .unsure }

    var body: some View {
        Group {
            if let danger = talk.danger {
                HelpView(sign: danger) { withAnimation { talk.dismissDanger() } }
            } else {
                conversation
            }
        }
        .task {
            if let message = DemoLaunch.talkMessage, talk.turns.isEmpty, talk.danger == nil { await send(message) }
        }
    }

    private var conversation: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(spacing: 28) {
                    if talk.turns.isEmpty { start } else {
                        ForEach(talk.turns) { turn in
                            TurnView(turn: turn, mood: mood, theme: theme).id(turn.id)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: talk.turns.count) { scrollToLast(scroller) }
            .onChange(of: talk.isThinking) { scrollToLast(scroller) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
        .detailBar(theme)
    }

    private func scrollToLast(_ scroller: ScrollViewProxy) {
        guard talk.turns.count > 1, let last = talk.turns.last else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { scroller.scrollTo(last.id, anchor: .top) }
    }

    // MARK: Before the first message

    private var start: some View {
        VStack(spacing: 0) {
            Buddy(mood: mood, isLively: true).frame(width: 140, height: 140)
            Headline(title: tr("What’s bothering you?"), detail: tr("Tell me, and I’ll check how your body is doing"), theme: theme)
                .padding(.top, 8)
                .padding(.bottom, 20)
            let examples = [tr("I think I’m getting a cold"), tr("Why is my heart beating so fast?"), tr("I’ve been so stressed lately"), tr("I slept badly")]
            ForEach(Array(examples.enumerated()), id: \.offset) { index, example in
                if index > 0 { RowLine(theme: theme) }
                LinkRow(title: example, theme: theme) { Task { await send(example) } }
            }
            SmallPrint(text: smallPrint, theme: theme).padding(.top, 20)
        }
    }

    private var smallPrint: String {
        let promise = tr("This chat isn’t saved and never leaves your iPhone.")
        switch status {
        case .ready: return tr("I’m an AI, not a doctor, and I can be wrong.") + "\n" + promise
        case .turnedOff: return tr("For now, I can only give short preset answers. To really chat with me, turn on Apple Intelligence in Settings.") + "\n" + promise
        case .notReady: return tr("My AI isn’t ready yet, so for now I can only give short preset answers.") + "\n" + promise
        case .unsupported: return tr("On this iPhone, I can only give short preset answers. I’m not a doctor.") + "\n" + promise
        }
    }

    // MARK: Writing

    private var canSend: Bool {
        !talk.isThinking && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(
                "",
                text: $draft,
                prompt: Text(talk.turns.isEmpty ? tr("What feels wrong?") : tr("Tell me more")).foregroundStyle(theme.sub),
                axis: .vertical
            )
            .lineLimit(1...4)
            .focused($isTyping)
            .font(.body)
            .foregroundStyle(theme.ink)
            .padding(.vertical, 12)
            .accessibilityLabel(tr("Your message"))
            Button {
                let message = draft
                draft = ""
                isTyping = false
                Task { await send(message) }
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(theme.background)
                    .frame(width: 44, height: 44)
                    .background(theme.ink.opacity(canSend ? 1 : 0.35), in: Circle())
            }
            .buttonStyle(Press())
            .disabled(!canSend)
            .accessibilityLabel(tr("Send"))
        }
        .padding(.leading, 20)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(theme.line, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(theme.background)
    }

    private func send(_ message: String) async {
        status = TalkEngine.status
        await talk.send(message) {
            // The sleep readings load with the Body tab, which may never have been open.
            if !today.isDemo {
                if today.report == nil { await today.load() } else { await today.refreshIfStale() }
            }
            return BodyFacts.make(
                score: freshScore,
                baseline: stress.baseline,
                restingHR: stress.todayRestingHR,
                sleep: today.report?.today?.sleep,
                sleepNeed: today.report?.today?.sleepNeed,
                vitals: today.sleepVitals
            )
        }
    }
}

// MARK: - One question and its answer

private struct TurnView: View {
    @Environment(TodayViewModel.self) private var today
    @Environment(AppRouter.self) private var router
    let turn: TalkModel.Turn
    let mood: BuddyMood
    let theme: Theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(turn.question)
                .font(.body)
                .foregroundStyle(theme.background)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(theme.ink, in: UnevenRoundedRectangle(
                    topLeadingRadius: 24, bottomLeadingRadius: 24, bottomTrailingRadius: 6, topTrailingRadius: 24, style: .continuous
                ))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)
            HStack(spacing: 12) {
                Buddy(mood: mood, isLively: turn.answer == nil).frame(width: 60, height: 60)
                if turn.answer == nil {
                    Text(tr("Let me check…")).font(.body).foregroundStyle(theme.sub)
                }
            }
            if let answer = turn.answer { reply(answer) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func reply(_ answer: String) -> some View {
        if let headline = turn.headline {
            Text(headline)
                .font(.title2.weight(.heavy))
                .foregroundStyle(theme.ink)
                .accessibilityAddTraits(.isHeader)
        }
        if !turn.facts.isEmpty {
            VStack(spacing: 0) {
                ForEach(turn.facts) { fact in
                    RowLine(theme: theme)
                    FactRow(title: fact.title, value: fact.text, theme: theme)
                }
                RowLine(theme: theme)
            }
        }
        Text(answer).font(.body).foregroundStyle(theme.ink).lineSpacing(4).textSelection(.enabled)
        if let care = turn.care {
            Text(care).font(.subheadline).foregroundStyle(theme.sub).lineSpacing(3)
            action.frame(maxWidth: .infinity).padding(.top, 6)
        }
    }

    /// The one thing to do next.
    @ViewBuilder
    private var action: some View {
        switch turn.topic {
        case .sick:
            let day = Calendar.current.startOfDay(for: today.report?.journalDay ?? today.report?.today?.day ?? .now)
            let isNoted = WellbeingLog.shared.tags(on: day).contains(.feelingSick)
            MainButton(title: isNoted ? tr("Logged. Tap to undo") : tr("Log that I feel sick today"), theme: theme) {
                Haptics.success()
                withAnimation(.snappy) { WellbeingLog.shared.toggle(.feelingSick, on: day) }
            }
        case .heart, .stress:
            MainButton(title: tr("Breathe for 1 minute"), theme: theme) { router.open(.breathe) }
        case .sleep:
            MainButton(title: tr("See how I slept"), theme: theme) { router.open(.sleep) }
        case .other:
            EmptyView()
        }
    }
}

private extension BodyFact {
    var title: String {
        switch kind {
        case .stress: tr("Stress now")
        case .heartRate: tr("Heart rate now")
        case .restingHeartRate: tr("Resting heart rate")
        case .sleepingHeartRate: tr("Sleeping heart rate")
        case .wristTemperature: tr("Wrist temperature")
        case .respiratoryRate: tr("Breathing rate")
        case .oxygenSaturation: tr("Blood oxygen")
        case .sleep: tr("Last sleep")
        }
    }

    var text: String {
        switch kind {
        case .stress:
            return StressLevel(score: Int(value)).word
        case .heartRate, .restingHeartRate, .sleepingHeartRate:
            let beats = "\(Int(value.rounded()))"
            guard let usual else { return tr("%@ beats per minute", beats) }
            return tr("%@ bpm, usually %@", beats, "\(Int(usual.rounded()))")
        case .wristTemperature:
            // As a change, like in the Health app: the value itself depends on the room.
            guard let usual, change != .usual else { return tr("As usual") }
            let difference = String(format: "%.1f°C", abs(value - usual))
            return value > usual ? tr("%@ above usual", difference) : tr("%@ below usual", difference)
        case .respiratoryRate:
            guard let usual else { return String(format: "%.1f", value) }
            return tr("%@, usually %@", String(format: "%.1f", value), String(format: "%.1f", usual))
        case .oxygenSaturation:
            guard let usual else { return "\(Int(value.rounded()))%" }
            return tr("%@, usually %@", "\(Int(value.rounded()))%", "\(Int(usual.rounded()))%")
        case .sleep:
            return formatDuration(value)
        }
    }
}

// MARK: - Get help

/// Shown instead of an answer. No readings and no generated words here.
private struct HelpView: View {
    @Environment(\.openURL) private var openURL
    let sign: DangerSign
    let back: () -> Void

    private var region: String? { Locale.autoupdatingCurrent.region?.identifier }

    var body: some View {
        let theme: Theme = sign == .medical ? .tense : .rested
        let emergency = HelpNumbers.emergency(region: region)
        DetailPage(theme: theme) {
            VStack(spacing: 0) {
                Buddy(mood: sign == .medical ? .tense : .sad).frame(width: 150, height: 150)
                switch sign {
                case .medical:
                    Headline(title: tr("Get help now"),
                             detail: tr("This could be an emergency. Don’t wait, and don’t rely on my readings."), theme: theme)
                        .padding(.top, 12)
                        .padding(.bottom, 32)
                    MainButton(title: tr("Call %@", emergency), theme: theme) { call(emergency) }
                case .selfHarm:
                    Headline(title: tr("You don’t have to go through this alone"),
                             detail: tr("Please talk to a real person right now: someone you trust, or someone on the phone who will listen."), theme: theme)
                        .padding(.top, 12)
                        .padding(.bottom, 32)
                    if let line = HelpNumbers.crisisLine(region: region) {
                        MainButton(title: tr("Call %@ to talk to someone", line), theme: theme) { call(line) }
                        TextLink(title: tr("In danger right now? Call %@", emergency), theme: theme) { call(emergency) }
                            .padding(.top, 10)
                    } else {
                        MainButton(title: tr("Call %@", emergency), theme: theme) { call(emergency) }
                    }
                }
                SmallPrint(text: tr("In another country? Call the local emergency number."), theme: theme)
                    .padding(.top, 18)
                TextLink(title: sign == .medical ? tr("That’s not what I meant. I’m OK") : tr("Back to the chat"), theme: theme, action: back)
                    .padding(.top, 18)
            }
        }
    }

    /// iOS asks before it dials.
    private func call(_ number: String) {
        if let url = URL(string: "tel:\(number)") { openURL(url) }
    }
}
