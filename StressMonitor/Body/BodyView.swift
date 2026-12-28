import Charts
import StressCore
import SwiftUI

/// How your body is doing: recovery as a blue character, then HRV, sleep,
/// activity, heart and body age, each with its answer already in the row.
struct BodyView: View {
    @Environment(TodayViewModel.self) private var model
    @Environment(StressViewModel.self) private var stress
    @Environment(AppRouter.self) private var router

    var body: some View {
        RootPage(theme: model.report?.today?.recovery == nil || model.phase != .loaded ? .unsure : .rested,
                 refresh: {
                     await model.load()
                     // The HRV row comes from the stress reading.
                     await stress.load()
                 }) { size in
            content(size: size)
        }
        .task {
            guard !DemoLaunch.isEnabled else { return }
            if model.phase == .idle { await model.load() }
        }
    }

    @ViewBuilder
    private func content(size: CGSize) -> some View {
        switch model.phase {
        case .idle, .loading:
            WaitingContent(title: tr("One moment"), detail: tr("Looking at your sleep and activity"), size: size)
        case .unavailable:
            WaitingContent(title: tr("I need an iPhone with an Apple Watch"), detail: tr("Health data is not available on this device."), size: size)
        case .failed(let message):
            WaitingContent(title: tr("I could not read your health data"), detail: message,
                           button: tr("Try again"), action: { Task { await model.load() } }, size: size)
        case .noData:
            NoDataContent(size: size) { await model.load() }
        case .loaded:
            if let report = model.report, let today = report.today {
                loaded(report, today: today, size: size)
            }
        }
    }

    private func activityAnswer(_ report: DailyReport, today: DaySummary) -> String {
        let now = stress.demoClock ?? .now
        let strain = today.strain.value
        let target = report.readiness?.targetStrain
        switch activityAdvice(ActivityStanding.make(days: model.activity, today: now), strain: strain, target: target, now: now) {
        case .enough: return tr("more than enough")
        case .daylight: return tr("get some sun")
        case .walk: return tr("take a walk")
        case .fine:
            guard let target else { return strain < 6 ? tr("not much yet") : tr("fairly active") }
            return strain >= target.lowerBound ? tr("just right") : tr("room for more")
        }
    }

    private func loaded(_ report: DailyReport, today: DaySummary, size: CGSize) -> some View {
        let theme: Theme = today.recovery == nil ? .unsure : .rested
        let side = min(186, max(120, size.height * 0.27))
        return VStack(spacing: 0) {
            Headline(title: headline(today.recovery), size: 44, theme: theme)
            HStack(spacing: 6) {
                Text(advice(report))
                if today.recovery != nil {
                    Button { router.open(.recovery) } label: {
                        Text(tr("Why?")).fontWeight(.bold).underline().foregroundStyle(theme.ink)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(Press())
                }
            }
            .font(.body)
            .foregroundStyle(theme.sub)
            .multilineTextAlignment(.center)
            .padding(.top, 6)
            Spacer(minLength: 4)
            Buddy(mood: today.recovery == nil ? .unsure : .rested, face: face(today.recovery), isLively: true)
                .frame(width: side, height: side)
            Spacer(minLength: 4)
            if let recovery = today.recovery {
                EndsBar(fraction: Double(recovery.value) / 100, low: tr("Tired"), high: tr("Fresh"),
                        tint: Palette.fixed(0x3F74E3), theme: theme)
                    .padding(.bottom, 4)
            }
            HRVRow(theme: theme)
            RowLine(theme: theme)
            LinkRow(title: tr("Sleep"), value: today.sleepPerformance.map(sleepAnswer) ?? tr("Not measured"), theme: theme) { router.open(.sleep) }
            RowLine(theme: theme)
            LinkRow(title: tr("Activity"), value: activityAnswer(report, today: today), theme: theme) { router.open(.activity) }
            RowLine(theme: theme)
            LinkRow(title: tr("Heart"), value: tr("ECG and blood pressure"), theme: theme) { router.open(.heart) }
            RowLine(theme: theme)
            LinkRow(title: tr("Body age"), value: bodyAgeAnswer, theme: theme) { router.open(.bodyAge) }
            RowLine(theme: theme)
            LinkRow(title: tr("Any alcohol or coffee today?"), theme: theme) { router.open(.journal) }
        }
        .frame(minHeight: size.height)
    }

    private func headline(_ recovery: RecoveryScore?) -> String {
        switch recovery?.zone {
        case .green: tr("Well recovered")
        case .yellow: tr("Half recovered")
        case .red: tr("Not recovered yet")
        case nil: tr("I do not know how rested you are")
        }
    }

    private func face(_ recovery: RecoveryScore?) -> BuddyMood? {
        switch recovery?.zone {
        case .yellow: .uneasy
        case .red: .sad
        default: nil
        }
    }

    private func advice(_ report: DailyReport) -> String {
        switch report.readiness?.level {
        case .push: tr("You can go hard today.")
        case .moderate: tr("Normal exercise is fine today.")
        case .rest: tr("Take it easy today.")
        case nil: tr("Wear your watch to bed for a week, and I will know.")
        }
    }

    private var bodyAgeAnswer: String {
        guard let estimate = model.bodyAge else { return tr("not known yet") }
        return bodyAgeDifference(estimate)
    }
}

func sleepAnswer(_ performance: Double) -> String {
    switch performance {
    case 0.9...: tr("Slept enough")
    case 0.75..<0.9: tr("Slept a little short")
    default: tr("Slept too little")
    }
}

/// The one thing to do about activity now, for the row and for its screen, so
/// the two never disagree.
private func activityAdvice(_ standing: ActivityStanding, strain: Double, target: ClosedRange<Double>?, now: Date) -> ActivityStanding.Advice {
    // Screenshots pretend it is late afternoon, too late for sun.
    let hour = DemoLaunch.isEnabled && DemoLaunch.state == "noon" ? 12 : Calendar.current.component(.hour, from: now)
    return standing.advice(hour: hour, isStrainAboveTarget: target.map { strain > $0.upperBound } ?? false)
}

func bodyAgeDifference(_ estimate: BodyAgeEstimate) -> String {
    // A rough estimate: whole years only, and under a year is no difference.
    let difference = (estimate.bodyAge - Double(estimate.chronologicalAge)).rounded()
    let years = "\(Int(abs(difference)))"
    if difference == 0 { return tr("about the same as your real age") }
    return difference < 0 ? tr("%@ years younger", years) : tr("%@ years older", years)
}

// MARK: - Recovery

/// The three things recovery is made of, then the last two weeks.
struct RecoveryView: View {
    @Environment(TodayViewModel.self) private var model
    @Environment(AppRouter.self) private var router

    var body: some View {
        let theme = Theme.rested
        DetailPage(theme: theme) {
            if let report = model.report, let recovery = report.today?.recovery {
                VStack(spacing: 0) {
                    Buddy(mood: .rested, isLively: true).frame(width: 120, height: 120)
                    Headline(title: tr("How I can tell"), detail: tr("%@ of 100 recovered", "\(recovery.value)"), theme: theme)
                        .padding(.bottom, 8)
                    part(tr("Heartbeat while asleep"), recovery.hrvPart,
                         detail: tr("The gaps between heartbeats (HRV) averaged %@ ms. This counts most.", "\(Int(recovery.nightlyHRVMs.rounded()))"), theme: theme)
                    RowLine(theme: theme)
                    part(tr("Heartbeat at rest"), recovery.restingHRPart, detail: tr("Slower than usual means better rested."), theme: theme)
                    RowLine(theme: theme)
                    part(tr("Sleep"), recovery.sleepPart, detail: tr("How much of what you need you got."), theme: theme)
                    RowLine(theme: theme)
                    HistoryChart(days: report.days, theme: theme).padding(.vertical, 20)
                    SmallPrint(text: tr("Each is compared with what is usual for you. This is an estimate, not a medical check."), theme: theme)
                        .padding(.bottom, 20)
                    MainButton(title: tr("Got it"), theme: theme) { router.back() }
                }
            }
        }
    }

    private func part(_ title: String, _ value: Double?, detail: String, theme: Theme) -> some View {
        let word: String = switch value {
        case nil: tr("Not measured")
        case .some(67...): tr("good")
        case .some(34..<67): tr("medium")
        default: tr("low")
        }
        return FactRow(title: title, value: word, detail: detail, theme: theme)
    }
}

/// Two weeks of recovery, sleep or activity as plain bars. A tap on a day
/// shows its value.
private struct HistoryChart: View {
    let days: [DaySummary]
    let theme: Theme

    enum Metric: CaseIterable {
        case recovery, sleep, activity

        var title: String {
            switch self {
            case .recovery: tr("Recovery")
            case .sleep: tr("Sleep")
            case .activity: tr("Activity")
            }
        }
    }

    @State private var metric: Metric = .recovery
    /// Where the finger is; nil once it lifts.
    @State private var touched: Date?
    @State private var selected: Date?

    private func value(_ day: DaySummary) -> Double? {
        switch metric {
        case .recovery: day.recovery.map { Double($0.value) }
        case .sleep: day.sleep.map { $0.asleep / 3600 }
        case .activity: day.strain.value
        }
    }

    private func text(_ value: Double) -> String {
        switch metric {
        case .recovery: tr("%@ of 100", "\(Int(value.rounded()))")
        case .sleep: formatDuration(value * 3600)
        case .activity: tr("%@ of 21", String(format: "%.1f", value))
        }
    }

    private var caption: String {
        let values = days.compactMap(value)
        if let selected, let day = days.first(where: { Calendar.current.isDate($0.day, inSameDayAs: selected) }) {
            let date = day.day.formatted(.dateTime.month().day().locale(L10n.locale))
            return "\(date)  \(value(day).map(text) ?? tr("Not measured"))"
        }
        guard !values.isEmpty else { return tr("Not measured") }
        return tr("On average %@. Tap a day to see it.", text(values.reduce(0, +) / Double(values.count)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Last 14 days")).font(.title2.weight(.heavy)).foregroundStyle(theme.ink)
            Picker(tr("What to show"), selection: $metric) {
                ForEach(Metric.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(caption).font(.callout).foregroundStyle(theme.sub)
            Chart {
                ForEach(days) { day in
                    if let value = value(day) {
                        BarMark(x: .value("Day", day.day, unit: .day), y: .value("Value", value), width: .ratio(0.6))
                            .foregroundStyle(Palette.fixed(0x3F74E3).opacity(isDimmed(day) ? 0.35 : 1))
                            .cornerRadius(6)
                    }
                }
            }
            .chartXSelection(value: $touched)
            .onChange(of: touched) { _, date in
                if let date { selected = date }
            }
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 3)) { _ in
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day().locale(L10n.locale))
                }
            }
            .frame(height: 150)
        }
    }

    private func isDimmed(_ day: DaySummary) -> Bool {
        guard let selected else { return false }
        return !Calendar.current.isDate(day.day, inSameDayAs: selected)
    }
}

// MARK: - Sleep

struct SleepView: View {
    @Environment(TodayViewModel.self) private var model

    var body: some View {
        let theme = Theme.night
        DetailPage(theme: theme) {
            if let report = model.report, let today = report.today, let night = today.sleep {
                VStack(spacing: 0) {
                    Headline(title: today.sleepPerformance.map(sleepAnswer) ?? tr("Sleep"), detail: detail(night, need: today.sleepNeed),
                             size: 44, theme: theme)
                    SleepingBuddy().frame(maxWidth: 290).padding(.vertical, 12)
                    if night.hasStages {
                        PartsBar(parts: [
                            part(tr("Deep"), night.deep, 0x6E6AE0),
                            part(tr("Light"), night.core, 0xA5A2F5),
                            part(tr("Dreaming"), night.rem, 0xFFD98A),
                            part(tr("Awake"), night.awake, 0xFFFFFF),
                        ], theme: theme)
                        .padding(.bottom, 20)
                    }
                    RowLine(theme: theme)
                    VitalFindings(readings: model.sleepVitals, theme: theme)
                    RowLine(theme: theme)
                    FactRow(title: tr("Fell asleep and woke up"), value: tr("%@ – %@", time(night.start), time(night.end)), theme: theme)
                    RowLine(theme: theme)
                    FactRow(title: tr("Last 7 nights together"),
                            // Under half an hour in a week is nothing to catch up on.
                            value: report.sleepDebt < 30 * 60 ? tr("Slept enough") : tr("%@ short", formatDuration(report.sleepDebt)),
                            detail: tr("Compared with what your body needs"), theme: theme)
                    ForEach(model.sleepVitals) { reading in
                        RowLine(theme: theme)
                        FactRow(title: reading.kind.title, value: reading.kind.text(reading), detail: reading.kind.usual(reading), theme: theme)
                    }
                    SmallPrint(text: report.todaySleepIsFromYesterday
                               ? tr("This is your last sleep, which ended yesterday. The next one shows up after you wake.")
                               : tr("Compared with your own last 14 nights. Not a medical check."), theme: theme)
                        .padding(.top, 16)
                }
            } else {
                VStack(spacing: 20) {
                    Headline(title: tr("I did not see you sleep"),
                             detail: tr("Wear your watch to bed and turn on Sleep Focus. In the morning it all shows up here."), theme: theme)
                    SleepingBuddy().frame(maxWidth: 290)
                }
                .padding(.top, 12)
            }
        }
    }

    private func detail(_ night: SleepNight, need: TimeInterval) -> String {
        let missing = need - night.asleep
        // Under a quarter of an hour is as good as enough.
        if missing < 15 * 60 { return tr("You slept %@, just what you need", formatDuration(night.asleep)) }
        return tr("You slept %@, %@ less than you need", formatDuration(night.asleep), formatDuration(missing))
    }

    private func part(_ name: String, _ duration: TimeInterval, _ color: UInt32) -> PartsBar.Part {
        PartsBar.Part(name: name, value: duration, text: formatDuration(duration), color: Palette.fixed(color))
    }

    private func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().locale(L10n.locale))
    }
}

/// The purple character asleep under a moon.
struct SleepingBuddy: View {
    var body: some View {
        Buddy(mood: .sleepy, isLively: true)
            .padding(.horizontal, 30)
            .overlay(alignment: .topTrailing) {
                Image(systemName: "moon.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(Palette.fixed(0xFFE27A))
            }
            .overlay(alignment: .topLeading) {
                Image(systemName: "zzz")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Palette.fixed(0xBFC1EC))
                    .padding(.top, 8)
            }
            .accessibilityHidden(true)
    }
}

/// Only what was different last night, in plain words.
private struct VitalFindings: View {
    let readings: [VitalReading]
    let theme: Theme

    var body: some View {
        let unusual = readings.filter(\.isUnusual)
        let known = readings.filter { $0.status != .learning }
        VStack(spacing: 0) {
            ForEach(unusual) { reading in
                Finding(title: title(reading), detail: reason(reading), theme: theme)
            }
            if known.isEmpty {
                Finding(title: tr("Still learning your nights"), detail: tr("After 5 nights I can tell what is unusual for you."), theme: theme)
            } else if unusual.isEmpty {
                Finding(title: tr("Everything as usual"), detail: tr("Heartbeat, breathing and temperature are like your other nights."), theme: theme)
            }
        }
    }

    private func title(_ reading: VitalReading) -> String {
        let isAbove = reading.status == .above
        let difference = abs(reading.deviation ?? 0)
        switch reading.kind {
        case .wristTemperature:
            let degrees = String(format: "%.1f°C", difference)
            return isAbove ? tr("Your wrist was %@ warmer than usual", degrees) : tr("Your wrist was %@ cooler than usual", degrees)
        case .heartRate:
            return isAbove ? tr("Your heart beat faster than usual") : tr("Your heart beat slower than usual")
        case .hrv:
            return isAbove ? tr("You were more relaxed than usual") : tr("You were tenser than usual")
        case .respiratoryRate:
            return isAbove ? tr("You breathed faster than usual") : tr("You breathed slower than usual")
        case .oxygenSaturation:
            return isAbove ? tr("Your blood oxygen was higher than usual") : tr("Your blood oxygen was lower than usual")
        }
    }

    private func reason(_ reading: VitalReading) -> String {
        reading.kind == .wristTemperature
            ? tr("A warm room or alcohol can do that. The start of a cold can too.")
            : tr("A late meal, alcohol, a short night or the start of a cold can do that.")
    }
}

extension VitalKind {
    var title: String {
        switch self {
        case .hrv: tr("Gaps between heartbeats")
        case .heartRate: tr("Heartbeats a minute")
        case .respiratoryRate: tr("Breaths a minute")
        case .oxygenSaturation: tr("Blood oxygen")
        case .wristTemperature: tr("Wrist temperature")
        }
    }

    /// Wrist temperature is shown as a change from your usual, like in the
    /// Health app, since the absolute value depends on the room.
    func text(_ reading: VitalReading) -> String {
        if self == .wristTemperature, let deviation = reading.deviation { return format(deviation, signed: true) }
        return format(reading.value)
    }

    func usual(_ reading: VitalReading) -> String {
        guard let low = reading.usualLow, let high = reading.usualHigh, let usual = reading.usual else {
            return tr("Needs 5 earlier nights")
        }
        if self == .wristTemperature {
            return tr("Usually %@ to %@", format(low - usual, signed: true), format(high - usual, signed: true))
        }
        return tr("Usually %@ to %@", format(low), format(high))
    }

    private func format(_ value: Double, signed: Bool = false) -> String {
        switch self {
        case .hrv: tr("%@ ms", "\(Int(value.rounded()))")
        case .heartRate: "\(Int(value.rounded()))"
        case .respiratoryRate: String(format: "%.1f", value)
        case .oxygenSaturation: String(format: "%.1f%%", value)
        case .wristTemperature: String(format: signed ? "%+.1f°C" : "%.1f°C", value)
        }
    }
}

// MARK: - Activity

/// What to do next: some sun, a walk or a rest. The sun climbs with the
/// minutes spent outdoors.
struct ActivityView: View {
    @Environment(TodayViewModel.self) private var model
    @Environment(StressViewModel.self) private var stress

    var body: some View {
        let theme = Theme.rested
        let now = stress.demoClock ?? .now
        DetailPage(theme: theme) {
            if let report = model.report, let today = report.today {
                let target = report.readiness?.targetStrain
                let strain = today.strain.value
                let standing = ActivityStanding.make(days: model.activity, today: now)
                let advice = activityAdvice(standing, strain: strain, target: target, now: now)
                VStack(spacing: 0) {
                    Headline(title: headline(advice, strain: strain, target: target),
                             detail: detail(advice, standing: standing, strain: strain, target: target), theme: theme)
                    if let daylight = standing.daylight {
                        SunScene(fraction: daylight.today / max(daylight.usual ?? 0, ActivityStanding.daylightGoal), theme: theme)
                            .padding(.top, 20)
                        SmallPrint(text: tr("The longer you are outdoors, the higher the sun climbs."), theme: theme).padding(.top, 8)
                    } else {
                        Buddy(mood: .rested, isLively: true).frame(width: 150, height: 150).padding(.top, 12)
                    }
                    VStack(spacing: 0) {
                        if let daylight = standing.daylight { goal(tr("Sun"), daylight, text: minutes) }
                        goal(tr("Walking"), standing.steps, text: { tr("%@ steps", stepText($0)) }, plain: stepText)
                        goal(tr("Exercise"), standing.exercise, text: minutes)
                    }
                    .padding(.top, 14)
                    Text(tr("How hard your heart worked"))
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 24)
                        .padding(.bottom, 14)
                    EndsBar(fraction: strain / 21, low: tr("Did not move"), high: tr("Gave it everything"),
                            tint: Palette.fixed(0x3F74E3), theme: theme,
                            target: target.map { ($0.lowerBound / 21)...($0.upperBound / 21) })
                    if target != nil {
                        SmallPrint(text: tr("The pale stretch is a good amount for today."), theme: theme).padding(.top, 8)
                    }
                    SmallPrint(text: tr("Counted from your heartbeat all day. An estimate, not a medical measurement."), theme: theme)
                        .padding(.top, 16)
                }
            }
        }
    }

    private func minutes(_ value: Double) -> String { tr("%@ min", "\(Int(value.rounded()))") }

    private func goal(_ title: String, _ amount: ActivityStanding.Amount, text: (Double) -> String,
                      plain: (Double) -> String = { "\(Int($0.rounded()))" }) -> GoalRow {
        GoalRow(title: title, value: text(amount.today),
                usual: amount.fraction == nil ? nil : amount.usual.map { tr("usually %@", plain($0)) },
                fraction: amount.fraction, tint: Palette.fixed(0x3F74E3), theme: .rested)
    }

    private func headline(_ advice: ActivityStanding.Advice, strain: Double, target: ClosedRange<Double>?) -> String {
        switch advice {
        case .enough: return tr("That is enough for today")
        case .daylight: return tr("Go and get some sun")
        case .walk: return tr("Go for a walk")
        case .fine:
            guard let target else { return strain < 6 ? tr("You have not moved much") : tr("You have been active") }
            return strain >= target.lowerBound ? tr("Just the right amount") : tr("You could move a bit more")
        }
    }

    private func detail(_ advice: ActivityStanding.Advice, standing: ActivityStanding, strain: Double, target: ClosedRange<Double>?) -> String? {
        switch advice {
        case .enough: return tr("Give your body a rest now")
        case .daylight:
            let spent = Int((standing.daylight?.today ?? 0).rounded())
            return spent < 1 ? tr("You have not been outdoors today") : tr("Only %@ minutes outdoors today", "\(spent)")
        case .walk: return tr("You have walked much less than usual today")
        case .fine:
            guard let target else { return nil }
            return strain >= target.lowerBound ? tr("It fits how recovered you are") : tr("A walk would do")
        }
    }
}

/// The character under an arc. The sun starts at the left end and is at the
/// top once `fraction` reaches 1.
private struct SunScene: View {
    let fraction: Double
    let theme: Theme

    var body: some View {
        GeometryReader { proxy in
            let radius = min(proxy.size.width / 2 - 30, proxy.size.height - 40)
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height - 14)
            let angle = Double.pi * (1 - min(max(fraction, 0), 1) / 2)
            Path { path in
                path.addArc(center: center, radius: radius, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            }
            .stroke(theme.line, style: StrokeStyle(lineWidth: 6, lineCap: .round, dash: [0.1, 15]))
            Buddy(mood: .rested, isLively: true)
                .frame(width: 142, height: 142)
                .position(x: center.x, y: proxy.size.height - 71)
            ZStack {
                Circle().fill(Palette.fixed(0xFFD98A).opacity(0.45)).frame(width: 62, height: 62)
                Circle().fill(Palette.fixed(0xF2AE3A)).frame(width: 42, height: 42)
            }
            .position(x: center.x + radius * cos(angle), y: center.y - radius * sin(angle))
        }
        .frame(height: 224)
        .accessibilityHidden(true)
    }
}

// MARK: - Body age

struct BodyAgeView: View {
    @Environment(TodayViewModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        let theme = Theme.rested
        DetailPage(theme: theme) {
            VStack(spacing: 0) {
                Buddy(mood: model.bodyAge == nil ? .unsure : .rested, isLively: true).frame(width: 230, height: 230)
                    .padding(.vertical, 12)
                if let estimate = model.bodyAge {
                    Headline(title: tr("Your body is %@", "\(Int(estimate.bodyAge.rounded()))"),
                             detail: tr("You are %@: %@", "\(estimate.chronologicalAge)", bodyAgeDifference(estimate)), theme: theme)
                        .padding(.bottom, 16)
                    ForEach(Array(estimate.factors.enumerated()), id: \.element.name) { index, factor in
                        if index > 0 { RowLine(theme: theme) }
                        FactRow(title: tr(factor.name), value: effect(factor.years), theme: theme)
                    }
                    SmallPrint(text: tr("A rough estimate from how you live. Not a medical measurement."), theme: theme).padding(.top, 16)
                } else if model.needsBirthday {
                    Headline(title: tr("I need your birthday"),
                             detail: tr("In the Health app, open your profile, tap Health Details and fill in your date of birth."), theme: theme)
                        .padding(.bottom, 24)
                    MainButton(title: tr("Open the Health app"), theme: theme) {
                        if let url = URL(string: "x-apple-health://") { openURL(url) }
                    }
                } else {
                    Headline(title: tr("I do not know yet"), detail: tr("I need a few days of steps, sleep and heartbeat first."), theme: theme)
                }
            }
        }
    }

    private func effect(_ years: Double) -> String {
        if abs(years) < 0.5 { return tr("hardly any difference") }
        return years < 0 ? tr("makes you younger") : tr("makes you older")
    }
}

// MARK: - Journal

/// What happened before a sleep, one tap each. The default is the day before
/// the next sleep (`DailyReport.journalDay`): for a late sleeper at 2 AM that
/// is still yesterday.
struct JournalView: View {
    @Environment(TodayViewModel.self) private var model
    @State private var showsEarlier = false

    var body: some View {
        let theme = Theme.rested
        let log = WellbeingLog.shared
        let calendar = Calendar.current
        let current = calendar.startOfDay(for: model.report?.journalDay ?? model.report?.today?.day ?? .now)
        let day = showsEarlier ? calendar.date(byAdding: .day, value: -1, to: current) ?? current : current
        let selected = log.tags(on: day)
        DetailPage(theme: theme) {
            VStack(spacing: 0) {
                Headline(title: tr("Any of these?"), detail: tr("One tap notes it, another takes it back"), theme: theme)
                Picker(tr("Day"), selection: $showsEarlier) {
                    Text(tr("Before next sleep")).tag(false)
                    Text(tr("Before last sleep")).tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.vertical, 20)
                ForEach(JournalTag.allCases) { tag in
                    let isOn = selected.contains(tag)
                    Button {
                        Haptics.success()
                        withAnimation(.snappy) { log.toggle(tag, on: day) }
                    } label: {
                        HStack(spacing: 16) {
                            Image(systemName: tag.systemImage)
                                .font(.title3)
                                .foregroundStyle(theme.sub)
                                .frame(width: 32)
                            Text(tag.title).font(.body.weight(.bold)).foregroundStyle(theme.ink)
                            Spacer(minLength: 8)
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                .font(.title2)
                                .foregroundStyle(isOn ? theme.ink : theme.sub.opacity(0.5))
                        }
                        .frame(minHeight: 58)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(Press())
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    RowLine(theme: theme)
                }
                SmallPrint(text: tr("After a few weeks I can tell you which of these leaves you less recovered."), theme: theme)
                    .padding(.top, 20)
            }
        }
    }
}
