import StressCore
import SwiftUI

/// The third page: what you can do and what today was like, as plain rows.
struct TodayPage: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchRouter.self) private var router
    let now: Date

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Button { router.path.append(.hrv) } label: {
                        let hrv = model.hrvStatus(at: now)
                        WatchRow(title: "HRV", value: hrv.short, number: hrv.milliseconds.map { "\($0)" }, opens: true)
                    }
                    .buttonStyle(.plain)
                    button(tr("Measure now"), value: tr("Sit still for 1 minute")) { router.sheet = .measure }
                    button(tr("How do you feel?"), value: lastFeeling) { router.sheet = .mood }
                    button(tr("Breathe with me"), value: breathed) { router.sheet = .breathe }
                    button(tr("Today’s stress"), value: stress) { router.path.append(.detail) }
                    WatchRow(title: tr("Slept"), value: model.lastNight.map { formatDuration($0.asleep) } ?? tr("No reading"))
                    WatchRow(title: tr("Steps"), value: model.stepsToday.map { Int($0.rounded()).formatted() } ?? "--").id("activity")
                    WatchRow(title: tr("Daylight"), value: model.daylightMinutesToday.map { tr("%@ min", "\(Int($0.rounded()))") } ?? "--")
                    AlertsToggle()
                    Button {
                        Task { await model.refresh(force: true) }
                    } label: {
                        Text(model.isRefreshing ? tr("Checking…") : tr("Refresh")).font(.body.weight(.bold)).frame(maxWidth: .infinity)
                    }
                    .disabled(model.isRefreshing || model.isDemo)
                    .padding(.top, 8)
                    UpdatedLine(now: now).padding(.top, 6)
                }
                .padding(.horizontal, 6)
            }
            .task {
                #if DEBUG
                if DemoLaunch.isEnabled, let target = DemoLaunch.scrollTarget {
                    try? await Task.sleep(for: .milliseconds(500))
                    proxy.scrollTo(target, anchor: .top)
                }
                #endif
            }
        }
        .containerBackground(.black, for: .tabView)
    }

    private func button(_ title: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { WatchRow(title: title, value: value, opens: true) }.buttonStyle(.plain)
    }

    private var lastFeeling: String {
        WellbeingLog.shared.moodEntries(on: now).last?.mood.title ?? tr("Tap to log it")
    }

    private var breathed: String {
        tr("%@ min today", "\(Int((WellbeingLog.shared.breathingSeconds(on: now) / 60).rounded()))")
    }

    private var stress: String {
        guard let score = model.analysis?.current else { return tr("No reading") }
        return model.freshness(at: now) == .fresh ? score.level.headline : timeAgo(score.date, now: now)
    }
}

/// A name, its answer under it, and an arrow when it opens something.
struct WatchRow: View {
    let title: String
    let value: String
    /// Shown before the value, larger.
    var number: String?
    var opens = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body.weight(.bold))
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if let number { Text(number).font(.title3.weight(.bold)) }
                        Text(value).font(.footnote).foregroundStyle(.secondary)
                    }
                    .monospacedDigit()
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if opens {
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 9)
            Rectangle().fill(Palette.fixed(0x333333)).frame(height: 1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Alerts

private struct AlertsToggle: View {
    private var alerts: StressAlerts { StressAlerts.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(
                get: { alerts.isEnabled },
                set: { enabled in Task { await alerts.setEnabled(enabled) } }
            )) {
                Text(tr("Stress alerts")).font(.body.weight(.bold))
            }
            .tint(Palette.fixed(0xF4683F))
            Text(alerts.isBlocked
                 ? tr("Notifications are off for Phewy. Turn them on in the Watch app on your iPhone.")
                 : tr("I’ll tap your wrist when you get stressed, then about every 30 minutes while it lasts. After 3 in a row, I’ll stay quiet for up to 2 hours. Add me to your watch face and I can tell you sooner."))
                .font(.caption2)
                .foregroundStyle(alerts.isBlocked ? Palette.fair : Color.secondary)
        }
        .padding(.vertical, 8)
    }
}
