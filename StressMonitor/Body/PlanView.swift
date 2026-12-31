import StressCore
import SwiftUI

/// "Well rested, you can push today", at the top of the first screen. Opens
/// today's plan.
struct PlanChip: View {
    let theme: Theme
    @Environment(TodayViewModel.self) private var model
    @Environment(AppRouter.self) private var router

    var body: some View {
        if let plan = model.report?.plan, model.phase == .loaded {
            Button { router.open(.plan) } label: {
                HStack(spacing: 7) {
                    Buddy(mood: .rested, face: plan.recovery.zone.face).frame(width: 28, height: 28)
                    Text(tr("%@. %@", plan.recovery.zone.headline, plan.headline))
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).opacity(0.6)
                }
                .foregroundStyle(theme.ink)
                .padding(.leading, 7)
                .padding(.trailing, 13)
                .frame(minHeight: 40)
                .background(theme.line, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(Press())
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityHint(tr("Shows today’s plan"))
        }
    }
}

/// How hard to go today: the answer, the load so far on the way to a target
/// that fits, and what would get you there.
struct PlanView: View {
    @Environment(TodayViewModel.self) private var model
    @Environment(AppRouter.self) private var router

    var body: some View {
        let theme = Theme.rested
        DetailPage(theme: theme) {
            if let report = model.report, let plan = report.plan {
                VStack(spacing: 0) {
                    Buddy(mood: .rested, face: plan.recovery.zone.face, isLively: true).frame(width: 150, height: 150)
                    Headline(title: plan.headline, detail: plan.status == .more ? plan.reservation : plan.nextStep, size: 40, theme: theme)
                    if let walk = plan.briskWalkMinutes, let jog = plan.jogMinutes {
                        Text(tr("Either one will do"))
                            .font(.body)
                            .foregroundStyle(theme.sub)
                            .padding(.top, 8)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 12) { choices(walk: walk, jog: jog, theme: theme) }
                            VStack(spacing: 12) { choices(walk: walk, jog: jog, theme: theme) }
                        }
                        .padding(.top, 14)
                    }
                    Text(tr("How much you’ve done today: %@", plan.soFar))
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 28)
                        .padding(.bottom, 14)
                    EndsBar(fraction: plan.strain / 21, low: tr("Barely moved"), high: tr("All out"),
                            tint: Palette.fixed(0x3F74E3), theme: theme,
                            target: (plan.targetStrain.lowerBound / 21)...(plan.targetStrain.upperBound / 21))
                    // Past the target the bar covers it.
                    if plan.status != .tooMuch {
                        SmallPrint(text: tr("The lighter part is a good target for today."), theme: theme).padding(.top, 8)
                    }
                    RowLine(theme: theme).padding(.top, 18)
                    LinkRow(title: tr("Recovery"), value: plan.recovery.zone.headline, theme: theme) { router.open(.recovery) }
                    RowLine(theme: theme)
                    LinkRow(title: tr("Sleep"), value: report.today?.sleepPerformance.map(sleepAnswer) ?? tr("No reading"), theme: theme) {
                        router.open(.sleep)
                    }
                    RowLine(theme: theme)
                    LinkRow(title: tr("Activity"), theme: theme) { router.open(.activity) }
                    RowLine(theme: theme)
                    MorningReminder(theme: theme).padding(.vertical, 14)
                    SmallPrint(text: tr("Based on how you recovered and how much you usually move. An estimate, not medical advice. Stop if you feel unwell."), theme: theme)
                }
            } else {
                VStack(spacing: 20) {
                    Buddy(mood: .unsure, isLively: true).frame(width: 150, height: 150)
                    Headline(title: tr("I can’t tell how rested you are"), detail: missingNight(model.report), theme: theme)
                }
            }
        }
    }

    @ViewBuilder
    private func choices(walk: Int, jog: Int, theme: Theme) -> some View {
        choice(tr("Brisk walk"), minutes: walk, systemImage: "figure.walk", theme: theme)
        choice(tr("Easy jog"), minutes: jog, systemImage: "figure.run", theme: theme)
    }

    private func choice(_ title: String, minutes: Int, systemImage: String, theme: Theme) -> some View {
        VStack(spacing: 4) {
            Image(systemName: systemImage).font(.title2.weight(.semibold)).frame(height: 32)
            Text(title).font(.body.weight(.bold))
            Text(tr("about %@ min", "\(minutes)")).font(.title3.weight(.heavy)).monospacedDigit()
        }
        .lineLimit(1)
        .foregroundStyle(theme.ink)
        .frame(minWidth: 130, maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(theme.line, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Offers the notification after waking to someone who does not get it yet.
private struct MorningReminder: View {
    let theme: Theme
    @State private var notifier = PhoneNotifier.shared
    @AppStorage(PhoneNotifier.Kind.sleep.storageKey) private var isKindOn = true
    @State private var isSwitching = false

    var body: some View {
        if notifier.isBlocked {
            SmallPrint(text: tr("Notifications are off for Phewy. Turn them on in the Settings app."), theme: theme)
        } else if notifier.isEnabled && isKindOn {
            SmallPrint(text: tr("I’ll tell you every day after you wake up."), theme: theme)
        } else {
            PillButton(title: tr("Tell me every day after I wake up"), systemImage: "bell", theme: theme) {
                isSwitching = true
                Task {
                    await notifier.enableMorningOnly()
                    isSwitching = false
                }
            }
            .disabled(isSwitching)
        }
    }
}
