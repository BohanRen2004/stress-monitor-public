import Charts
import StressCore
import SwiftUI

struct TodayView: View {
    @Environment(TodayViewModel.self) private var model
    @Environment(StressViewModel.self) private var stress
    /// Switches to the Stress tab, for the card at the top.
    var openStress: () -> Void = {}

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 14) {
                        content
                        Text(tr("Recovery, strain, sleep and body age are estimates from Apple Watch data, inspired by WHOOP-style metrics but calculated with StressMonitor's own formulas. They are not medical measurements."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                    .padding(.horizontal)
                    .padding(.bottom)
                }
                .screenBackground()
                .navigationTitle(tr("Today"))
                .refreshable { await reload() }
                .task {
                    #if DEBUG
                    if DemoLaunch.isEnabled {
                        stress.loadDemo()
                        model.loadDemo()
                        if let target = DemoLaunch.scrollTarget {
                            try? await Task.sleep(for: .milliseconds(500))
                            proxy.scrollTo(target, anchor: .top)
                        }
                        return
                    }
                    #endif
                    if model.phase == .idle { await model.load() }
                }
                #if DEBUG
                .toolbar {
                    if !DemoLaunch.isEnabled {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(tr("Demo data")) {
                                stress.loadDemo()
                                model.loadDemo()
                            }
                        }
                    }
                }
                #endif
            }
        }
    }

    /// The card at the top comes from the stress model, so both reload.
    private func reload() async {
        async let stressLoad: Void = stress.load()
        await model.load()
        await stressLoad
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle, .loading:
            ProgressView().padding(.top, 80)
        case .unavailable:
            MessageCard(title: tr("Health data unavailable"), message: tr("Use an iPhone paired with an Apple Watch."))
        case .failed(let message):
            MessageCard(title: tr("Could not read Health data"), message: message)
        case .noData:
            NoDataCard { await reload() }
        case .loaded:
            if let report = model.report, let today = report.today {
                ScreenSubtitle(isDemo: model.isDemo)
                StressNowCard(open: openStress)
                HeroCard(today: today)
                if let readiness = report.readiness {
                    ReadinessCard(readiness: readiness, zone: today.recovery?.zone, strainSoFar: today.strain.value, sleepDebt: report.sleepDebt).id("readiness")
                }
                RecoveryCard(recovery: today.recovery, respiratoryRate: model.respiratoryRate).id("recovery")
                SleepCard(today: today, sleepDebt: report.sleepDebt, isFromYesterday: report.todaySleepIsFromYesterday).id("sleep")
                if !model.sleepVitals.isEmpty {
                    SleepVitalsCard(readings: model.sleepVitals).id("vitals")
                }
                StrainCard(strain: today.strain).id("strain")
                JournalCard(day: report.journalDay ?? today.day).id("journal")
                TagImpactCard(days: report.days).id("impact")
                BodyAgeCard(estimate: model.bodyAge, needsBirthday: model.needsBirthday).id("bodyAge")
                WeeklyRecapCard(days: report.days).id("week")
                TrendsCard(days: report.days).id("trends")
            }
        }
    }
}

/// Today's date under the large title, plus a "Demo data" tag in demo mode.
struct ScreenSubtitle: View {
    var isDemo = false

    var body: some View {
        HStack {
            Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day().locale(L10n.locale)))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
            if isDemo {
                Pill(text: tr("Demo data"), tint: Palette.fair, systemImage: "wand.and.stars")
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, -6)
    }
}

// MARK: - Hero

private struct HeroCard: View {
    let today: DaySummary

    private var zoneTitle: String {
        switch today.recovery?.zone {
        case .green: tr("Recovered")
        case .yellow: tr("Partly recovered")
        case .red: tr("Low recovery")
        case nil: tr("Recovery not available yet")
        }
    }

    var body: some View {
        VStack(spacing: 18) {
            ScoreDial(
                fraction: Double(today.recovery?.value ?? 0) / 100,
                gradient: .recovery,
                lineWidth: 18,
                dimmed: today.recovery == nil,
                ends: (low: tr("Tired"), high: tr("Fresh"))
            ) {
                DialReading(
                    title: tr("Recovery"),
                    headline: zoneTitle,
                    tint: today.recovery?.zone.color ?? .secondary,
                    value: today.recovery.map { "\($0.value)%" }
                )
            }
            .frame(width: 220, height: 220)
            .padding(.top, 4)

            HStack(spacing: 12) {
                MiniStat(
                    title: tr("Strain"),
                    value: String(format: "%.1f", today.strain.value),
                    unit: "/ 21",
                    fraction: today.strain.value / 21,
                    tint: Palette.strain,
                    systemImage: "flame.fill"
                )
                MiniStat(
                    title: tr("Sleep"),
                    value: today.sleep.map { formatDuration($0.asleep) } ?? "--",
                    unit: today.sleepPerformance.map { tr("%@%% of need", "\(Int(($0 * 100).rounded()))") } ?? "",
                    fraction: today.sleepPerformance ?? 0,
                    tint: Palette.sleep,
                    systemImage: "moon.zzz.fill"
                )
            }
        }
        .frame(maxWidth: .infinity)
        .card()
    }
}

private struct MiniStat: View {
    let title: String
    let value: String
    let unit: String
    let fraction: Double
    let tint: Color
    let systemImage: String

    var body: some View {
        HStack(spacing: 10) {
            ProgressRing(fraction: fraction, tint: tint, lineWidth: 5) {
                Image(systemName: systemImage).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(value)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                Text(unit).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(Palette.inset, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Readiness

private struct ReadinessCard: View {
    let readiness: ReadinessAdvice
    let zone: RecoveryZone?
    let strainSoFar: Double
    let sleepDebt: TimeInterval

    private var title: String {
        switch readiness.level {
        case .push: tr("Ready to push")
        case .moderate: tr("Train moderately")
        case .rest: tr("Prioritize recovery")
        }
    }

    private var symbol: String {
        switch readiness.level {
        case .push: "figure.run"
        case .moderate: "figure.walk"
        case .rest: "bed.double.fill"
        }
    }

    private var tint: Color {
        switch readiness.level {
        case .push: Palette.good
        case .moderate: Palette.fair
        case .rest: Palette.poor
        }
    }

    private var detail: String {
        switch readiness.level {
        case .push: tr("Your body has recovered well. A hard session is a good fit today.")
        case .moderate where zone == .green:
            tr("Recovery looks good, but you are carrying sleep debt. Keep training steady rather than all-out.")
        case .moderate: tr("Recovery is middling. Keep training steady rather than all-out.")
        case .rest: tr("Recovery is low. Favor rest, walking, stretching or an easy session.")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                IconBadge(systemImage: symbol, tint: tint, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Training readiness")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(title).font(.title3.weight(.bold))
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            StrainTargetBar(target: readiness.targetStrain, current: strainSoFar)
            if sleepDebt >= 3600 {
                Label(tr("Sleep debt this week: %@", formatDuration(sleepDebt)), systemImage: "moon.zzz")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

/// A 0–21 strain scale with today's target band and the strain so far.
private struct StrainTargetBar: View {
    let target: ClosedRange<Double>
    let current: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(tr("Target strain %@–%@", "\(Int(target.lowerBound))", "\(Int(target.upperBound))"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.strain)
                Spacer()
                Text(tr("So far %@", String(format: "%.1f", current)))
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
            }
            GeometryReader { proxy in
                let width = proxy.size.width
                let x: (Double) -> CGFloat = { value in width * CGFloat(min(max(value / 21, 0), 1)) }
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.track).frame(height: 10)
                    Capsule()
                        .fill(Palette.strain.opacity(0.35))
                        .frame(width: max(10, x(target.upperBound) - x(target.lowerBound)), height: 10)
                        .offset(x: x(target.lowerBound))
                    Capsule()
                        .fill(Palette.strain)
                        .frame(width: max(10, x(current)), height: 10)
                    Circle()
                        .fill(.white)
                        .frame(width: 18, height: 18)
                        .shadow(color: .black.opacity(0.25), radius: 2)
                        .overlay(Circle().strokeBorder(Palette.strain, lineWidth: 3))
                        .offset(x: min(max(x(current) - 9, 0), width - 18))
                }
            }
            .frame(height: 18)
            HStack {
                Text("0")
                Spacer()
                Text("21")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Recovery

private struct RecoveryCard: View {
    let recovery: RecoveryScore?
    let respiratoryRate: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: tr("Recovery"), systemImage: "bolt.heart.fill", tint: recovery?.zone.color ?? Palette.good,
                          trailing: recovery.map { "\($0.value)%" })
            if let recovery {
                ContributorRow(systemImage: "waveform.path.ecg", title: tr("Overnight HRV"),
                               detail: tr("%@ ms", "\(Int(recovery.nightlyHRVMs.rounded()))"), part: recovery.hrvPart)
                ContributorRow(systemImage: "heart.fill", title: tr("Resting heart rate"),
                               detail: recovery.restingHRPart == nil ? tr("Not yet today") : tr("vs. your normal"), part: recovery.restingHRPart)
                ContributorRow(systemImage: "bed.double.fill", title: tr("Sleep"), detail: tr("vs. your need"), part: recovery.sleepPart)
                if let respiratoryRate {
                    HStack(spacing: 12) {
                        IconBadge(systemImage: "lungs.fill", tint: Palette.calm, size: 28)
                        Text(tr("Respiratory rate")).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(tr("%@ /min", String(format: "%.1f", respiratoryRate)))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                    }
                }
                Text(tr("Recovery = 55% overnight HRV + 25% resting heart rate + 20% sleep, each compared with your own baseline."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(tr("Needs at least 7 days of HRV history and an HRV reading from your last sleep or soon after waking."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

/// One input to a score: symbol, name, detail and a 0–100 meter.
private struct ContributorRow: View {
    let systemImage: String
    let title: String
    let detail: String
    let part: Double?

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemImage: systemImage, tint: part.map { RecoveryZone(score: Int($0)).color } ?? .secondary, size: 28)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                if let part {
                    Meter(fraction: part / 100, tint: RecoveryZone(score: Int(part)).color, height: 6)
                } else {
                    Meter(fraction: 0, height: 6)
                }
            }
        }
    }
}

// MARK: - Sleep

private struct SleepCard: View {
    let today: DaySummary
    let sleepDebt: TimeInterval
    /// No sleep has ended today yet, so this is still the one from yesterday.
    var isFromYesterday = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("Sleep"), systemImage: "moon.zzz.fill", tint: Palette.sleep,
                          trailing: today.sleepPerformance.map { tr("%@%% of need", "\(Int(($0 * 100).rounded()))") })
            if let night = today.sleep {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(formatDuration(night.asleep))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(tr("of %@ needed", formatDuration(today.sleepNeed))).foregroundStyle(.secondary)
                }
                if night.hasStages {
                    StageBar(night: night)
                }
                HStack(spacing: 10) {
                    SleepFact(systemImage: "bed.double.fill", title: tr("Bedtime"),
                              value: night.start.formatted(.dateTime.hour().minute().locale(L10n.locale)))
                    SleepFact(systemImage: "sun.max.fill", title: tr("Wake"),
                              value: night.end.formatted(.dateTime.hour().minute().locale(L10n.locale)))
                    SleepFact(systemImage: "checkmark.seal.fill", title: tr("Efficiency"),
                              value: "\(Int((night.efficiency * 100).rounded()))%")
                }
                Label(tr("Sleep debt, last 7 nights: %@", formatDuration(sleepDebt)), systemImage: "hourglass")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if isFromYesterday {
                    Label(tr("This is your last sleep, which ended yesterday. Recovery is based on it until your next sleep is recorded."), systemImage: "clock.arrow.circlepath")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(tr("No sleep recorded last night. Wear Apple Watch to bed with Sleep Focus or a sleep schedule turned on."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

private struct SleepFact: View {
    let systemImage: String
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: systemImage)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct StageBar: View {
    let night: SleepNight

    private struct Stage: Identifiable {
        var id: String { name }
        let name: String
        let duration: TimeInterval
        let color: Color
    }

    private var stages: [Stage] {
        [
            Stage(name: tr("Deep"), duration: night.deep, color: Color(red: 0.36, green: 0.27, blue: 0.85)),
            Stage(name: tr("Core"), duration: night.core, color: Palette.sleep),
            Stage(name: tr("REM"), duration: night.rem, color: Palette.calm),
            Stage(name: tr("Awake"), duration: night.awake, color: Palette.fair),
        ]
    }

    var body: some View {
        let total = max(stages.map(\.duration).reduce(0, +), 1)
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { proxy in
                HStack(spacing: 3) {
                    ForEach(stages) { stage in
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(stage.color)
                            .frame(width: max(0, proxy.size.width * stage.duration / total - 3))
                    }
                }
            }
            .frame(height: 18)
            HStack(alignment: .top, spacing: 0) {
                ForEach(stages) { stage in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Circle().fill(stage.color).frame(width: 7, height: 7)
                            Text(stage.name).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        Text(formatDuration(stage.duration)).font(.caption.weight(.semibold)).monospacedDigit()
                        Text("\(Int((stage.duration / total * 100).rounded()))%").font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

// MARK: - Sleep vitals

/// Last sleep's HRV, heart rate, breathing, blood oxygen and wrist
/// temperature, each against your own earlier nights.
private struct SleepVitalsCard: View {
    let readings: [VitalReading]

    private var unusual: Int { readings.filter(\.isUnusual).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(
                title: tr("Sleep vitals"), systemImage: "waveform.path.ecg.rectangle.fill",
                tint: unusual > 0 ? Palette.fair : Palette.sleep,
                trailing: unusual > 0 ? tr("%@ outside your usual range", "\(unusual)") : nil
            )
            ForEach(readings) { reading in
                VitalRow(reading: reading)
            }
            Text(tr("Each value is compared with your own last 14 nights. A value outside your usual range is not a diagnosis: a late meal, alcohol, a warm room or the start of a cold can all move it."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }
}

private struct VitalRow: View {
    let reading: VitalReading

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemImage: reading.kind.systemImage, tint: tint, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(reading.kind.title).font(.subheadline.weight(.semibold))
                Text(rangeText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(valueText)
                    .font(.system(.body, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                Text(statusText).font(.caption2.weight(.semibold)).foregroundStyle(tint)
            }
        }
    }

    private var tint: Color {
        switch reading.status {
        case .usual: Palette.good
        case .above, .below: Palette.fair
        case .learning: .secondary
        }
    }

    private var statusText: String {
        switch reading.status {
        case .usual: tr("Usual")
        case .above: tr("Above usual")
        case .below: tr("Below usual")
        case .learning: tr("Learning")
        }
    }

    /// Wrist temperature is shown as a change from your usual, like in the
    /// Health app, since the absolute value depends on the room.
    private var valueText: String {
        if reading.kind == .wristTemperature, let deviation = reading.deviation {
            return reading.kind.format(deviation, signed: true)
        }
        return reading.kind.format(reading.value)
    }

    private var rangeText: String {
        guard let low = reading.usualLow, let high = reading.usualHigh, let usual = reading.usual else {
            return tr("Needs 5 earlier nights")
        }
        if reading.kind == .wristTemperature {
            return tr("Usual: %@ to %@", reading.kind.format(low - usual, signed: true), reading.kind.format(high - usual, signed: true))
        }
        return tr("Usual: %@ to %@", reading.kind.format(low), reading.kind.format(high))
    }
}

extension VitalKind {
    var title: String {
        switch self {
        case .hrv: tr("HRV")
        case .heartRate: tr("Heart rate")
        case .respiratoryRate: tr("Respiratory rate")
        case .oxygenSaturation: tr("Blood oxygen")
        case .wristTemperature: tr("Wrist temperature")
        }
    }

    var systemImage: String {
        switch self {
        case .hrv: "waveform.path.ecg"
        case .heartRate: "heart.fill"
        case .respiratoryRate: "lungs.fill"
        case .oxygenSaturation: "drop.fill"
        case .wristTemperature: "thermometer.medium"
        }
    }

    func format(_ value: Double, signed: Bool = false) -> String {
        switch self {
        case .hrv: tr("%@ ms", "\(Int(value.rounded()))")
        case .heartRate: tr("%@ bpm", "\(Int(value.rounded()))")
        case .respiratoryRate: tr("%@ /min", String(format: "%.1f", value))
        case .oxygenSaturation: String(format: "%.1f%%", value)
        case .wristTemperature: String(format: signed ? "%+.1f °C" : "%.1f °C", value)
        }
    }
}

// MARK: - Strain

private struct StrainCard: View {
    let strain: StrainScore

    private static let zoneColors: [Color] = [
        Color.gray.opacity(0.6), Palette.calm, Palette.good, Palette.fair, Palette.poor,
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("Strain"), systemImage: "flame.fill", tint: Palette.strain)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(format: "%.1f", strain.value))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("/ 21").foregroundStyle(.secondary)
            }
            Meter(fraction: strain.value / 21, tint: Palette.strain, height: 8)

            Text(tr("Time in heart-rate zones")).font(.subheadline.weight(.semibold)).padding(.top, 4)
            let longest = max(strain.minutesInZones.max() ?? 0, 1)
            VStack(spacing: 8) {
                ForEach(Array(strain.minutesInZones.enumerated()), id: \.offset) { index, minutes in
                    HStack(spacing: 10) {
                        Text(tr("Zone %@", "\(index + 1)"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 58, alignment: .leading)
                        Meter(fraction: minutes / longest, tint: Self.zoneColors[min(index, 4)], height: 10)
                        Text(tr("%@ min", "\(Int(minutes.rounded()))"))
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .frame(width: 56, alignment: .trailing)
                    }
                }
            }
            Text(tr("Zones are 50–100% of max heart rate. More time in higher zones builds strain faster, with diminishing returns near 21."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }
}

// MARK: - Body age

private struct BodyAgeCard: View {
    let estimate: BodyAgeEstimate?
    let needsBirthday: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("Body age"), systemImage: "figure.stand", tint: Palette.accent)
            if let estimate {
                let difference = estimate.bodyAge - Double(estimate.chronologicalAge)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(format: "%.1f", estimate.bodyAge))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(tr("years · actual age %@", "\(estimate.chronologicalAge)")).foregroundStyle(.secondary)
                }
                if abs(difference) >= 0.1 {
                    Pill(
                        text: difference < 0
                            ? tr("%@ years younger", String(format: "%.1f", -difference))
                            : tr("%@ years older", String(format: "%.1f", difference)),
                        tint: difference < 0 ? Palette.good : Palette.fair,
                        systemImage: difference < 0 ? "arrow.down.right" : "arrow.up.right"
                    )
                }
                VStack(spacing: 10) {
                    ForEach(estimate.factors, id: \.name) { factor in
                        let years = (factor.years * 10).rounded() / 10
                        HStack {
                            Text(tr(factor.name)).font(.subheadline)
                            Spacer()
                            Text(years == 0 ? "±0" : tr("%@ y", String(format: "%+.1f", years)))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(years > 0 ? Palette.fair : (years < 0 ? Palette.good : Color.secondary))
                        }
                        .padding(.vertical, 2)
                    }
                }
                .padding(12)
                .background(Palette.inset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(tr("A rough lifestyle estimate from resting heart rate, cardio fitness, steps and sleep. Not a medical measurement."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if needsBirthday {
                Text(tr("Add your date of birth in the Health app (Profile > Health Details) to see a body age estimate."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text(tr("Not enough data yet: needs resting heart rate, cardio fitness, steps or sleep."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

// MARK: - Trends

private struct TrendsCard: View {
    let days: [DaySummary]

    enum Metric: String, CaseIterable, Identifiable {
        case recovery, strain, sleep, stress
        var id: String { rawValue }

        var title: String {
            switch self {
            case .recovery: tr("Recovery")
            case .strain: tr("Strain")
            case .sleep: tr("Sleep")
            case .stress: tr("Stress")
            }
        }
    }

    @State private var metric: Metric = .recovery

    private func value(_ day: DaySummary) -> Double? {
        switch metric {
        case .recovery: day.recovery.map { Double($0.value) }
        case .strain: day.strain.value
        case .sleep: day.sleep.map { $0.asleep / 3600 }
        case .stress: day.averageStress
        }
    }

    private func color(_ day: DaySummary) -> Color {
        switch metric {
        case .recovery: day.recovery?.zone.color ?? .gray
        case .strain: Palette.strain
        case .sleep: Palette.sleep
        case .stress: StressLevel(score: Int((day.averageStress ?? 0).rounded())).color
        }
    }

    private var domain: ClosedRange<Double> {
        switch metric {
        case .recovery, .stress: 0...100
        case .strain: 0...21
        case .sleep: 0...max(10, (days.compactMap { $0.sleep?.asleep }.max() ?? 0) / 3600 + 1)
        }
    }

    private func formatted(_ value: Double) -> String {
        switch metric {
        case .recovery: "\(Int(value.rounded()))%"
        case .strain: String(format: "%.1f", value)
        case .sleep: formatDuration(value * 3600)
        case .stress: "\(Int(value.rounded()))"
        }
    }

    var body: some View {
        let values = days.compactMap(value)
        let average = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("Last 14 days"), systemImage: "chart.bar.fill", tint: Palette.accent)
            Picker(tr("Metric"), selection: $metric) {
                ForEach(Metric.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            if let average {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(formatted(average))
                        .font(.system(.title2, design: .rounded).weight(.bold))
                        .monospacedDigit()
                    Text(tr("14-day average")).font(.footnote).foregroundStyle(.secondary)
                }
            }

            Chart {
                ForEach(days) { day in
                    if let value = value(day) {
                        BarMark(x: .value("Day", day.day, unit: .day), y: .value("Value", value), width: .ratio(0.6))
                            .foregroundStyle(color(day).gradient)
                            .cornerRadius(4)
                    }
                }
                if metric == .sleep, let need = days.last?.sleepNeed {
                    RuleMark(y: .value("Need", need / 3600))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(Color.secondary)
                        .annotation(position: .top, alignment: .leading) {
                            Text(tr("Need")).font(.caption2).foregroundStyle(.secondary)
                        }
                } else if let average {
                    RuleMark(y: .value("Average", average))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(Color.secondary)
                }
            }
            .chartYScale(domain: domain)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 3)) { _ in
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day().locale(L10n.locale))
                }
            }
            .frame(height: 190)
        }
        .card()
    }
}

// MARK: - Helpers

extension RecoveryZone {
    var color: Color {
        switch self {
        case .red: Palette.poor
        case .yellow: Palette.fair
        case .green: Palette.good
        }
    }
}
