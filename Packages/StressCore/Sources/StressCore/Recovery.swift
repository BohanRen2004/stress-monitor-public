import Foundation

public enum RecoveryZone: String, Sendable, Codable {
    case red
    case yellow
    case green

    public init(score: Int) {
        switch score {
        case ..<34: self = .red
        case 34..<67: self = .yellow
        default: self = .green
        }
    }
}

/// How ready the body is today, 0...100 %. Inspired by WHOOP's Recovery but
/// its own transparent formula:
///
///     hrvPart   = 55 + 20 * z(ln overnight HRV)     higher HRV than usual → better
///     rhrPart   = 55 - 20 * z(resting HR)           lower resting HR → better
///     sleepPart = 100 * sleep performance
///     recovery  = 0.55 * hrvPart + 0.25 * rhrPart + 0.20 * sleepPart
///
/// Each part is clamped to 0...100. Missing parts are dropped and the weights
/// of the remaining ones rescaled.
///
/// Overnight HRV is the average of the readings taken asleep, compared with
/// the same average on your other nights (`BaselineBuilder.buildOvernight`).
/// Sleeping HRV is higher than waking HRV, so the two are never mixed.
public struct RecoveryScore: Sendable, Equatable {
    public let value: Int
    public let zone: RecoveryZone
    public let hrvPart: Double
    public let restingHRPart: Double?
    public let sleepPart: Double?
    public let nightlyHRVMs: Double
}

public enum RecoveryCalculator {
    static let hrvWeight = 0.55
    static let restingHRWeight = 0.25
    static let sleepWeight = 0.20

    public static func score(
        nightlyHRVMs: Double,
        restingHR: Double?,
        sleepPerformance: Double?,
        baseline: Baseline
    ) -> RecoveryScore {
        // NaN (only possible with a damaged baseline) would crash Int(_:).
        func clamp(_ value: Double) -> Double { value.isNaN ? 50 : min(max(value, 0), 100) }

        let hrvZ = (log(nightlyHRVMs) - baseline.lnHRVMedian) / baseline.lnHRVSpread
        let hrvPart = clamp(55 + 20 * hrvZ)

        var restingHRPart: Double?
        if let restingHR, let median = baseline.restingHRMedian, let spread = baseline.restingHRSpread {
            restingHRPart = clamp(55 - 20 * (restingHR - median) / spread)
        }
        let sleepPart = sleepPerformance.map { clamp($0 * 100) }

        var weighted = hrvWeight * hrvPart
        var weights = hrvWeight
        if let restingHRPart {
            weighted += restingHRWeight * restingHRPart
            weights += restingHRWeight
        }
        if let sleepPart {
            weighted += sleepWeight * sleepPart
            weights += sleepWeight
        }

        let value = Int((weighted / weights).rounded())
        return RecoveryScore(
            value: value,
            zone: RecoveryZone(score: value),
            hrvPart: hrvPart,
            restingHRPart: restingHRPart,
            sleepPart: sleepPart,
            nightlyHRVMs: nightlyHRVMs
        )
    }

    /// Average HRV of the readings taken asleep during `night`, or `nil` when
    /// there were none. Averaged in log space, matching how baselines are built.
    ///
    /// - Parameter asleep: Readings taken asleep, from `SleepAnalyzer.split`.
    public static func overnightHRV(asleep: [HRVSample], night: SleepNight) -> Double? {
        let during = asleep.filter { reading in
            let midpoint = reading.date.addingTimeInterval(reading.duration / 2)
            return reading.sdnnMs > 0 && midpoint >= night.start && midpoint <= night.end
        }
        guard !during.isEmpty else { return nil }
        return exp(during.map { log($0.sdnnMs) }.reduce(0, +) / Double(during.count))
    }

    /// The estimate used when there are no sleeping readings to compare, for
    /// example when no sleep is recorded: average HRV from falling asleep to
    /// an hour after waking, or the first reading of the morning when there
    /// is none. Compare it with the stress baseline.
    public static func nightlyHRV(
        samples: [HRVSample],
        night: SleepNight?,
        day: Date,
        calendar: Calendar = .current
    ) -> Double? {
        if let night {
            let window = night.start...night.end.addingTimeInterval(3600)
            let during = samples.filter { window.contains($0.date) && $0.sdnnMs > 0 }
            if !during.isEmpty {
                // Average in log space, matching how the baseline is built.
                return exp(during.map { log($0.sdnnMs) }.reduce(0, +) / Double(during.count))
            }
        }
        let startOfDay = calendar.startOfDay(for: day)
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: startOfDay) ?? startOfDay.addingTimeInterval(12 * 3600)
        // A reading from before the night began says nothing about the night.
        let earliest = max(startOfDay, night?.start ?? startOfDay)
        return samples
            .filter { $0.date >= earliest && $0.date < noon && $0.sdnnMs > 0 }
            .min { $0.date < $1.date }?
            .sdnnMs
    }
}

/// What today's recovery suggests for training, as a load to aim for.
///
/// The target follows what you are used to: a day that is light for a runner
/// is a hard one for someone who mostly sits. It is a share of your usual
/// daily load, rest days included.
public struct ReadinessAdvice: Sendable, Equatable {
    public enum Level: String, Sendable {
        case push
        case moderate
        case rest
    }

    public let level: Level
    /// TRIMP, see `DayPlan`.
    public let targetLoad: ClosedRange<Double>

    /// The usual load is kept between these. The floor is about 20 minutes of
    /// moderate exercise a day, what health guidelines ask of everyone; it
    /// also stands in until enough days are known.
    static let usualLoadRange = 45.0...250.0

    public static func make(recovery: RecoveryScore, sleepDebt: TimeInterval, usualLoad: Double? = nil) -> ReadinessAdvice {
        var level: Level = switch recovery.zone {
        case .green: .push
        case .yellow: .moderate
        case .red: .rest
        }
        // Carrying more than 2 hours of sleep debt caps the day at moderate.
        if level == .push && sleepDebt > 2 * 3600 {
            level = .moderate
        }
        let usual = min(max(usualLoad ?? 0, usualLoadRange.lowerBound), usualLoadRange.upperBound)
        let share: ClosedRange<Double> = switch level {
        case .push: 1.2...2.2
        case .moderate: 0.7...1.3
        case .rest: 0...0.6
        }
        return ReadinessAdvice(level: level, targetLoad: (share.lowerBound * usual)...(share.upperBound * usual))
    }
}
