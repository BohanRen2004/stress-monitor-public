import Charts
import StressCore
import SwiftUI

/// The second page: today as a column of cards.
struct TodayPage: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchRouter.self) private var router
    let now: Date

    /// A fresh reading in the high band: suggest a minute of slow breathing.
    private var showsBreathingNudge: Bool {
        model.phase == .ready && model.freshness(at: now) == .fresh && model.analysis?.current?.level == .high
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 8) {
                    if showsBreathingNudge {
                        Button { router.sheet = .breathe } label: { BreathingNudge() }
                            .buttonStyle(.plain)
                    }
                    Button { router.path.append(.detail) } label: { HRVTrendCard(now: now) }
                        .buttonStyle(.plain)
                    SleepCard().id("sleep")
                    Button { router.sheet = .mood } label: { MoodCard(now: now) }
                        .buttonStyle(.plain)
                        .id("mood")
                    Button { router.sheet = .breathe } label: { BreatheCard(now: now) }
                        .buttonStyle(.plain)
                        .id("breathe")
                    ActivityRow().id("activity")
                    AlertsToggle()
                    UpdatedLine(now: now).padding(.top, 4)
                    if model.isDemo {
                        Text(tr("Demo data")).font(.footnote).foregroundStyle(.orange)
                    }
                }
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
        .navigationTitle(tr("Today"))
        .containerBackground(Palette.accent.opacity(0.18).gradient, for: .tabView)
    }
}

// MARK: - Card

/// A rounded tile with a tinted symbol, a title and an optional accessory.
struct WatchCard<Content: View>: View {
    let title: String
    let systemImage: String
    var tint: Color = Palette.accent
    var accessory: String? = "chevron.right"
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(.footnote, design: .rounded).weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let accessory {
                    Image(systemName: accessory)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(accessory.hasPrefix("plus") ? tint : Color.secondary)
                }
            }
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.inset, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - Breathing nudge

private struct BreathingNudge: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wind")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.black.opacity(0.75))
            VStack(alignment: .leading, spacing: 0) {
                Text(tr("Take a minute"))
                    .font(.system(.headline, design: .rounded))
                Text(tr("Slow breathing may help you settle."))
                    .font(.caption2)
                    .lineLimit(2)
            }
            .foregroundStyle(.black.opacity(0.8))
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.calm, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - HRV trend

private struct HRVTrendCard: View {
    @Environment(WatchModel.self) private var model
    let now: Date

    private var readings: [HRVSample] { model.todayHRV }

    /// Room above and below the readings so the line never touches the edge.
    private var range: ClosedRange<Double> {
        let values = readings.map(\.sdnnMs) + [model.analysis?.baseline?.hrvMedianMs].compactMap { $0 }
        let low = (values.min() ?? 20) * 0.85
        let high = (values.max() ?? 80) * 1.1
        return low...max(high, low + 10)
    }

    private var day: ClosedRange<Date> {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 3600)
        return start...end
    }

    var body: some View {
        WatchCard(title: tr("HRV trend"), systemImage: "waveform.path.ecg", tint: Palette.accent) {
            if readings.count < 2 {
                Text(tr("The trend appears after two readings today."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                if let latest = readings.last {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(Int(latest.sdnnMs.rounded()))")
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .monospacedDigit()
                        Text("ms").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        if let normal = model.analysis?.baseline?.hrvMedianMs {
                            Text(tr("Normal %@ ms", "\(Int(normal.rounded()))"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Chart {
                    // Sleep is shaded: those readings count toward recovery, not stress.
                    ForEach(model.analysis?.todaySleep ?? [], id: \.start) { interval in
                        RectangleMark(
                            xStart: .value("Asleep", interval.start),
                            xEnd: .value("Awake", interval.end),
                            yStart: .value("Low", range.lowerBound),
                            yEnd: .value("High", range.upperBound)
                        )
                            .foregroundStyle(Palette.sleep.opacity(0.25))
                    }
                    if let normal = model.analysis?.baseline?.hrvMedianMs {
                        RuleMark(y: .value("Normal", normal))
                            .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    ForEach(readings, id: \.date) { reading in
                        LineMark(x: .value("Time", reading.date), y: .value("HRV", reading.sdnnMs))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                            .foregroundStyle(Palette.accent.opacity(0.6))
                        PointMark(x: .value("Time", reading.date), y: .value("HRV", reading.sdnnMs))
                            .symbolSize(18)
                            .foregroundStyle(Palette.accent)
                    }
                }
                .chartXScale(domain: day)
                .chartYScale(domain: range)
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { value in
                        // Bare 24-hour numbers: "上午12时" or "12 AM" crowd a Watch chart.
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text("\(Calendar.current.component(.hour, from: date))")
                            }
                        }
                    }
                }
                .frame(height: 64)
            }
        }
    }
}

// MARK: - Sleep

private struct SleepCard: View {
    @Environment(WatchModel.self) private var model

    /// Eight hours, the usual target; the iPhone's Today tab has the personal need.
    private let need: TimeInterval = 8 * 3600

    var body: some View {
        WatchCard(title: tr("Sleep"), systemImage: "bed.double.fill", tint: Palette.sleep, accessory: nil) {
            HStack(spacing: 10) {
                ProgressRing(fraction: (model.lastNight?.asleep ?? 0) / need, tint: Palette.sleep, lineWidth: 6) {
                    Image(systemName: "moon.fill")
                        .font(.caption)
                        .foregroundStyle(Palette.sleep)
                }
                .frame(width: 40, height: 40)
                if let night = model.lastNight {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(formatDuration(night.asleep))
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .monospacedDigit()
                        Text(tr("%@ – %@", night.start.formatted(.dateTime.hour().minute()), night.end.formatted(.dateTime.hour().minute())))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(tr("No sleep recorded"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Mood

private struct MoodCard: View {
    let now: Date

    var body: some View {
        let entries = WellbeingLog.shared.moodEntries(on: now)
        WatchCard(title: tr("How you feel"), systemImage: "face.smiling", tint: Palette.good, accessory: "plus.circle.fill") {
            if entries.isEmpty {
                Text(tr("Tap to log how you feel right now."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    ForEach(entries.suffix(5)) { entry in
                        VStack(spacing: 1) {
                            Image(systemName: entry.mood.systemImage)
                                .font(.body)
                                .foregroundStyle(entry.mood.tint)
                            Text(entry.date.formatted(.dateTime.hour().minute()))
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Breathe

private struct BreatheCard: View {
    let now: Date

    var body: some View {
        let seconds = WellbeingLog.shared.breathingSeconds(on: now)
        WatchCard(title: tr("Breathe"), systemImage: "wind", tint: Palette.calm) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(Int((seconds / 60).rounded()))")
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.calm)
                Text(tr("min today")).font(.caption2).foregroundStyle(.secondary)
            }
        }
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
                Label(tr("High-stress alerts"), systemImage: "bell.badge")
                    .font(.footnote.weight(.semibold))
            }
            .tint(Palette.poor)
            Text(alerts.isBlocked
                 ? tr("Notifications are off for StressMonitor. Turn them on in the Watch app on iPhone.")
                 : tr("A tap on the wrist when a new reading is high. At most every 2 hours."))
                .font(.caption2)
                .foregroundStyle(alerts.isBlocked ? Palette.fair : Color.secondary)
        }
        .padding(10)
        .background(Palette.inset, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - Daylight and steps

private struct ActivityRow: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            tile(title: tr("Daylight"), systemImage: "sun.max.fill", tint: Palette.fair,
                 value: model.daylightMinutesToday.map { "\(Int($0.rounded()))" } ?? "--", unit: tr("min"))
            tile(title: tr("Steps"), systemImage: "figure.walk", tint: Palette.good,
                 value: model.stepsToday.map { Int($0.rounded()).formatted() } ?? "--", unit: nil)
        }
    }

    private func tile(title: String, systemImage: String, tint: Color, value: String, unit: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: systemImage)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(.headline, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit { Text(unit).font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.inset, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
