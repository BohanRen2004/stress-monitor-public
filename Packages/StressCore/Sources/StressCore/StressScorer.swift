import Foundation

/// Transparent, rule-based stress estimate. No machine learning.
///
///     hrvLoad  = -(ln(HRV) - baselineMedian) / baselineSpread
///     hrLoad   =  (heart rate during the reading - baselineMedian) / baselineSpread
///     rhrLoad  =  (today's resting HR - baselineMedian) / baselineSpread
///     combined = 0.5 * hrvLoad + 0.3 * hrLoad + 0.2 * rhrLoad
///     score    = clamp(30 + 20 * combined, 0, 100)
///
/// Missing parts are left out and the remaining weights rescaled to add up to 1.
/// So a reading right at your baseline scores about 30 (Low), about 2 robust
/// standard deviations worse than usual scores about 70 (High).
///
/// Only readings taken awake are scored, against a baseline of readings taken
/// awake (`SleepAnalyzer.split`). HRV is higher and heart rate lower in sleep,
/// so a baseline that mixed the two made every waking reading look tense.
///
/// The heart-rate-during-reading part was added after testing on the public
/// WESAD dataset (see validation/): in a lab stress test heart rate rose far
/// more reliably than HRV fell, because talking changes breathing and HRV.
public struct StressScorer: Sendable {
    public struct Config: Sendable {
        public var hrvWeight = 0.5
        public var readingHRWeight = 0.3
        public var restingHRWeight = 0.2
        public var scoreAtBaseline = 30.0
        public var pointsPerSpread = 20.0
        /// HRV readings taken during a workout or this long after it are
        /// skipped, because exercise lowers HRV for reasons unrelated to stress.
        public var postWorkoutRecovery: TimeInterval = 30 * 60

        public init() {}
    }

    public var config: Config

    public init(config: Config = Config()) {
        self.config = config
    }

    public func score(hrv: HRVSample, restingHR: Double?, baseline: Baseline) -> StressScore {
        let hrvZ = (log(hrv.sdnnMs) - baseline.lnHRVMedian) / baseline.lnHRVSpread

        var restingHRZ: Double?
        if let restingHR, let median = baseline.restingHRMedian, let spread = baseline.restingHRSpread {
            restingHRZ = (restingHR - median) / spread
        }

        var heartRateZ: Double?
        if let heartRate = hrv.heartRate, let median = baseline.readingHRMedian, let spread = baseline.readingHRSpread {
            heartRateZ = (heartRate - median) / spread
        }

        var parts = [(config.hrvWeight, -hrvZ)]
        if let heartRateZ { parts.append((config.readingHRWeight, heartRateZ)) }
        if let restingHRZ { parts.append((config.restingHRWeight, restingHRZ)) }
        let totalWeight = parts.reduce(0.0) { $0 + $1.0 }
        let combined = parts.reduce(0.0) { $0 + $1.0 * $1.1 } / totalWeight

        let raw = config.scoreAtBaseline + config.pointsPerSpread * combined
        // NaN (only possible with a damaged baseline) would crash Int(_:).
        let value = raw.isNaN ? Int(config.scoreAtBaseline) : Int(min(max(raw, 0), 100).rounded())

        return StressScore(
            date: hrv.date,
            value: value,
            level: StressLevel(score: value),
            hrvMs: hrv.sdnnMs,
            hrvZ: hrvZ,
            restingHRZ: restingHRZ,
            heartRate: hrv.heartRate,
            heartRateZ: heartRateZ,
            hrvChangeFromBaseline: hrv.sdnnMs / baseline.hrvMedianMs - 1
        )
    }

    /// True when any part of the reading falls inside a workout or its
    /// recovery window. A five-minute reading that starts just before a
    /// workout is affected by it too.
    public func isAffectedByWorkout(_ sample: HRVSample, workouts: [DateInterval]) -> Bool {
        workouts.contains { workout in
            let end = workout.end.addingTimeInterval(config.postWorkoutRecovery)
            return sample.end >= workout.start && sample.date <= end
        }
    }

    /// Scores every usable reading in `samples`, oldest first.
    public func scores(
        for samples: [HRVSample],
        restingHR: Double?,
        workouts: [DateInterval],
        baseline: Baseline
    ) -> [StressScore] {
        samples
            .filter { $0.sdnnMs > 0 && !isAffectedByWorkout($0, workouts: workouts) }
            .sorted { $0.date < $1.date }
            .map { score(hrv: $0, restingHR: restingHR, baseline: baseline) }
    }
}
