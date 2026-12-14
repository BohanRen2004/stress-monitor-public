import Foundation

/// Personal "normal" built from the previous N days of your own data.
///
/// There are two kinds, with the same fields. The stress baseline describes
/// single readings taken awake (`BaselineBuilder.build`). The overnight
/// baseline describes whole nights, one value each (`buildOvernight`), and is
/// what recovery compares last night with.
public struct Baseline: Sendable, Equatable, Codable {
    /// Median of ln(SDNN). HRV is roughly log-normal, so we work in log space.
    public let lnHRVMedian: Double
    public let lnHRVSpread: Double
    public let restingHRMedian: Double?
    public let restingHRSpread: Double?
    /// Heart rate during HRV readings. Stress shows up here within minutes,
    /// while resting heart rate only moves from day to day.
    public var readingHRMedian: Double? = nil
    public var readingHRSpread: Double? = nil
    /// Distinct calendar days that contributed HRV readings.
    public let daysOfData: Int
    public let isCalibrated: Bool

    public var hrvMedianMs: Double { exp(lnHRVMedian) }

    /// False for a baseline that would produce NaN scores, e.g. a damaged
    /// transfer from the phone. `BaselineBuilder` never builds one.
    public var isUsable: Bool {
        func valid(_ median: Double?, _ spread: Double?) -> Bool {
            switch (median, spread) {
            case (nil, nil): true
            case let (median?, spread?): median.isFinite && spread.isFinite && spread > 0
            default: false
            }
        }
        return valid(lnHRVMedian, lnHRVSpread)
            && valid(restingHRMedian, restingHRSpread)
            && valid(readingHRMedian, readingHRSpread)
    }
}

public struct BaselineConfig: Sendable {
    /// How far back the baseline looks.
    public var windowDays = 30
    /// Below this many days we show nothing and say we are still learning.
    public var minimumDays = 7
    /// From this many days on the baseline counts as fully calibrated.
    public var calibratedDays = 14
    /// Spread floors stop tiny day-to-day noise from looking dramatic when the
    /// baseline happens to be very stable.
    public var minLnHRVSpread = 0.10
    public var minRestingHRSpread = 2.0
    public var minReadingHRSpread = 3.0
    /// Heart rate during readings joins the score once this many readings have it.
    public var minReadingHRCount = 10
    /// Spread floor for the overnight baseline. A night's average of dozens of
    /// readings moves far less than a single reading does.
    public var minOvernightLnHRVSpread = 0.08

    public init() {}
}

public enum BaselineBuilder {
    /// Builds a baseline from readings in `[end - windowDays, end)`.
    /// Pass the start of today as `end` so today never scores against itself.
    ///
    /// Pass only readings taken awake (`SleepAnalyzer.split`) for the stress
    /// baseline. Each day has one vote, shared equally by its readings: Apple
    /// Watch may take a hundred readings on one day and five on another, and
    /// a day spent sitting still should not outweigh the rest.
    public static func build(
        hrv: [HRVSample],
        restingHR: [RestingHRSample],
        endingBefore end: Date,
        config: BaselineConfig = BaselineConfig(),
        calendar: Calendar = .current
    ) -> Baseline? {
        guard let start = calendar.date(byAdding: .day, value: -config.windowDays, to: end) else {
            return nil
        }
        let window = start..<end

        let hrvInWindow = hrv.filter { window.contains($0.date) && $0.sdnnMs > 0 }
        let dayOfReading = hrvInWindow.map { calendar.startOfDay(for: $0.date) }
        let readingsPerDay: [Date: Int] = Dictionary(dayOfReading.map { ($0, 1) }, uniquingKeysWith: +)
        let days = readingsPerDay.count
        guard days >= config.minimumDays else { return nil }

        let lnValues = zip(hrvInWindow, dayOfReading).map { reading, day in
            (value: log(reading.sdnnMs), weight: 1 / Double(readingsPerDay[day] ?? 1))
        }
        guard let lnMedian = Statistics.weightedMedian(lnValues),
              let lnSpread = Statistics.weightedRobustSpread(lnValues) else { return nil }

        let resting = restingHRStatistics(restingHR, in: window, config: config)

        // Heart rate has its own count per day: not every reading has one.
        let withHeartRate = zip(hrvInWindow, dayOfReading).filter { reading, _ in (reading.heartRate ?? 0) > 0 }
        let hasReadingHR = withHeartRate.count >= config.minReadingHRCount
        let heartRatesPerDay: [Date: Int] = Dictionary(withHeartRate.map { ($0.1, 1) }, uniquingKeysWith: +)
        let heartRates = withHeartRate.map { reading, day in
            (value: reading.heartRate ?? 0, weight: 1 / Double(heartRatesPerDay[day] ?? 1))
        }

        return Baseline(
            lnHRVMedian: lnMedian,
            lnHRVSpread: max(lnSpread, config.minLnHRVSpread),
            restingHRMedian: resting?.median,
            restingHRSpread: resting?.spread,
            readingHRMedian: hasReadingHR ? Statistics.weightedMedian(heartRates) : nil,
            readingHRSpread: hasReadingHR
                ? Statistics.weightedRobustSpread(heartRates).map { max($0, config.minReadingHRSpread) }
                : nil,
            daysOfData: days,
            isCalibrated: days >= config.calibratedDays
        )
    }

    /// Builds the overnight baseline recovery compares last night with: one
    /// value per night, the average HRV of the readings taken asleep during
    /// that night's main sleep. `nil` until `minimumDays` nights have such
    /// readings, for example when the Watch is not worn to bed.
    ///
    /// - Parameters:
    ///   - asleep: Readings taken asleep, from `SleepAnalyzer.split`.
    ///   - end: The start of today, so last night is not part of its own baseline.
    public static func buildOvernight(
        asleep: [HRVSample],
        sleepSegments: [SleepSegment],
        restingHR: [RestingHRSample],
        endingBefore end: Date,
        config: BaselineConfig = BaselineConfig(),
        calendar: Calendar = .current
    ) -> Baseline? {
        guard !asleep.isEmpty,
              let start = calendar.date(byAdding: .day, value: -config.windowDays, to: end) else { return nil }

        var lnNights: [Double] = []
        for offset in 1...max(config.windowDays, 1) {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: end),
                  let night = SleepAnalyzer.night(endingOn: day, segments: sleepSegments, calendar: calendar),
                  let hrv = RecoveryCalculator.overnightHRV(asleep: asleep, night: night) else { continue }
            lnNights.append(log(hrv))
        }
        guard lnNights.count >= config.minimumDays,
              let lnMedian = Statistics.median(lnNights),
              let lnSpread = Statistics.robustSpread(lnNights) else { return nil }

        let resting = restingHRStatistics(restingHR, in: start..<end, config: config)
        return Baseline(
            lnHRVMedian: lnMedian,
            lnHRVSpread: max(lnSpread, config.minOvernightLnHRVSpread),
            restingHRMedian: resting?.median,
            restingHRSpread: resting?.spread,
            daysOfData: lnNights.count,
            isCalibrated: lnNights.count >= config.calibratedDays
        )
    }

    /// Apple Watch writes about one resting heart rate a day, so no weights.
    private static func restingHRStatistics(
        _ samples: [RestingHRSample],
        in window: Range<Date>,
        config: BaselineConfig
    ) -> (median: Double, spread: Double)? {
        let values = samples.filter { window.contains($0.date) }.map(\.bpm)
        guard let median = Statistics.median(values), let spread = Statistics.robustSpread(values) else { return nil }
        return (median, max(spread, config.minRestingHRSpread))
    }
}
