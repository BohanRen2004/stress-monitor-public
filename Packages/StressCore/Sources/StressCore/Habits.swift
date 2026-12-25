import Foundation

/// How much someone moved and was outdoors on one calendar day, from Health.
/// A value is nil when Health has nothing for that day.
public struct DailyActivity: Sendable, Equatable, Identifiable {
    public var id: Date { day }
    /// Start of the day.
    public let day: Date
    public let steps: Double?
    /// Minutes in daylight, measured by Apple Watch SE (2nd generation) or
    /// Series 6 and later.
    public let daylightMinutes: Double?
    public let exerciseMinutes: Double?

    public init(day: Date, steps: Double?, daylightMinutes: Double?, exerciseMinutes: Double?) {
        self.day = day
        self.steps = steps
        self.daylightMinutes = daylightMinutes
        self.exerciseMinutes = exerciseMinutes
    }
}

/// Today's movement and daylight next to a usual whole day.
public struct ActivityStanding: Sendable, Equatable {
    public struct Amount: Sendable, Equatable {
        public let today: Double
        /// Mean of the earlier days with a value. Nil with fewer than
        /// `minimumDays` of them.
        public let usual: Double?

        /// Today as a part of a usual day, 0...1. Nil without a usual day to
        /// compare with.
        public var fraction: Double? {
            guard let usual, usual >= 1 else { return nil }
            return min(max(today / usual, 0), 1)
        }
    }

    public enum Advice: String, Sendable {
        /// Enough strain for how recovered you are: rest.
        case enough
        /// Still daylight, and hardly any of it so far.
        case daylight
        /// Well under a usual day's steps.
        case walk
        /// Nothing to add.
        case fine
    }

    public let steps: Amount
    /// Nil when no day has any: a Watch that does not measure it.
    public let daylight: Amount?
    public let exercise: Amount

    public static let minimumDays = 3
    /// Minutes outdoors worth aiming for.
    public static let daylightGoal = 20.0

    /// - Parameter days: Any order; today's entry may be missing.
    public static func make(days: [DailyActivity], today: Date, calendar: Calendar = .current) -> ActivityStanding {
        let start = calendar.startOfDay(for: today)
        let current = days.first { $0.day == start }
        let earlier = days.filter { $0.day < start }

        func amount(_ value: (DailyActivity) -> Double?) -> Amount {
            let values = earlier.compactMap(value)
            return Amount(today: current.flatMap(value) ?? 0,
                          usual: values.count >= minimumDays ? StressPatterns.mean(values) : nil)
        }
        let measuresDaylight = days.contains { $0.daylightMinutes != nil }
        return ActivityStanding(
            steps: amount(\.steps),
            daylight: measuresDaylight ? amount(\.daylightMinutes) : nil,
            exercise: amount(\.exerciseMinutes)
        )
    }

    /// The one thing to do now.
    /// - Parameters:
    ///   - hour: 0...23. Nobody is sent out for sun in the dark, or for a
    ///     walk late at night.
    ///   - isStrainAboveTarget: The heart already worked more than recovery
    ///     allows today.
    public func advice(hour: Int, isStrainAboveTarget: Bool) -> Advice {
        if isStrainAboveTarget { return .enough }
        if let daylight, daylight.today < Self.daylightGoal, (8..<16).contains(hour) { return .daylight }
        if let fraction = steps.fraction, fraction < 0.6, (8..<21).contains(hour) { return .walk }
        return .fine
    }
}

/// One past day, for finding what goes together with a calmer day.
public struct HabitDay: Sendable, Equatable {
    public let day: Date
    /// Mean stress score of the readings taken awake.
    public let averageStress: Double
    /// The sleep that ended this day, in hours.
    public let sleepHours: Double?

    public init(day: Date, averageStress: Double, sleepHours: Double?) {
        self.day = day
        self.averageStress = averageStress
        self.sleepHours = sleepHours
    }
}

/// Days with a habit against days without it, found without any notes.
public struct HabitEffect: Sendable, Equatable, Identifiable {
    public enum Habit: String, Sendable, CaseIterable {
        /// At least 7 hours of sleep the night before.
        case enoughSleep
        /// At least 20 minutes in daylight that day.
        case daylight
        /// More steps than on the middle day.
        case moreSteps
    }

    /// The days on one side of the comparison.
    public struct Side: Sendable, Equatable {
        public let days: Int
        /// Days whose average stress was Low.
        public let calmDays: Int
        public let averageStress: Double

        public var level: StressLevel { StressLevel(score: Int(averageStress.rounded())) }
    }

    public var id: Habit { habit }
    public let habit: Habit
    public let with: Side
    public let without: Side

    /// Points of stress less on days with the habit. Negative when those days
    /// were tenser.
    public var relief: Double { without.averageStress - with.averageStress }
    /// Large enough, over enough days, to say out loud.
    public var isClear: Bool {
        abs(relief) >= HabitAnalyzer.clearDifference && min(with.days, without.days) >= HabitAnalyzer.daysToBeSure
    }
}

public enum HabitAnalyzer {
    /// Each side needs this many days before a habit is compared at all.
    public static let minimumDays = 5
    /// And this many before it makes the headline.
    public static let daysToBeSure = 7
    /// A smaller difference in average stress is "about the same".
    public static let clearDifference = 4.0
    public static let sleepHours = 7.0

    /// Every habit with enough days on both sides, the biggest difference
    /// first. Days where Health has no value for a habit are left out of it.
    public static func effects(days: [HabitDay], activity: [DailyActivity]) -> [HabitEffect] {
        let byDay = Dictionary(activity.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        let steps = days.compactMap { byDay[$0.day]?.steps }
        let middle = Statistics.median(steps)

        return HabitEffect.Habit.allCases.compactMap { habit -> HabitEffect? in
            var with: [Double] = []
            var without: [Double] = []
            for day in days {
                let has: Bool? = switch habit {
                case .enoughSleep: day.sleepHours.map { $0 >= sleepHours }
                case .daylight: byDay[day.day]?.daylightMinutes.map { $0 >= ActivityStanding.daylightGoal }
                case .moreSteps: middle.flatMap { middle in byDay[day.day]?.steps.map { $0 > middle } }
                }
                guard let has else { continue }
                if has { with.append(day.averageStress) } else { without.append(day.averageStress) }
            }
            guard with.count >= minimumDays, without.count >= minimumDays else { return nil }
            return HabitEffect(habit: habit, with: side(with), without: side(without))
        }
        .sorted { abs($0.relief) > abs($1.relief) }
    }

    private static func side(_ values: [Double]) -> HabitEffect.Side {
        HabitEffect.Side(
            days: values.count,
            calmDays: values.filter { StressLevel(score: Int($0.rounded())) == .low }.count,
            averageStress: values.reduce(0, +) / Double(values.count)
        )
    }
}
