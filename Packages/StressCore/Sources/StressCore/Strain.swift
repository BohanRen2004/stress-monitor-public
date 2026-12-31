import Foundation

public struct HeartRateSample: Sendable, Equatable {
    public let date: Date
    public let bpm: Double

    public init(date: Date, bpm: Double) {
        self.date = date
        self.bpm = bpm
    }
}

/// Cardiovascular load for a day on a 0...21 scale, like WHOOP's Strain.
///
/// Uses Edwards' TRIMP: minutes spent in each heart-rate zone (as % of max HR)
/// multiplied by the zone number, 1 (50–60 %) to 5 (90–100 %). The total is
/// mapped onto 0...21 with diminishing returns:
///
///     strain = 21 * (1 - exp(-TRIMP / 213))
///
/// so 60 minutes in zone 3 (TRIMP 180) is about 12, and each extra point is
/// harder to earn. Apple Watch samples heart rate every few minutes outside
/// workouts, so each reading counts until the next one, for at most 10 minutes.
public struct StrainScore: Sendable, Equatable {
    public let value: Double
    public let trimp: Double
    /// Minutes in zones 1...5.
    public let minutesInZones: [Double]
    /// Minutes with a heart rate at all. Few of them mean the Watch was off,
    /// not that the day was quiet.
    public var minutesMeasured: Double = 0
}

public enum StrainCalculator {
    static let scale = 213.0
    static let maxGap: TimeInterval = 10 * 60

    /// Tanaka's formula; 190 bpm (age 25) when age is unknown.
    public static func maxHeartRate(age: Int?) -> Double {
        208 - 0.7 * Double(age ?? 25)
    }

    public static func strain(samples: [HeartRateSample], from start: Date, to end: Date, maxHeartRate: Double) -> StrainScore {
        let sorted = samples.filter { $0.date >= start && $0.date < end }.sorted { $0.date < $1.date }
        var minutes = [Double](repeating: 0, count: 5)
        var measured = 0.0

        for (index, sample) in sorted.enumerated() {
            let next = index + 1 < sorted.count ? sorted[index + 1].date : end
            let duration = min(next.timeIntervalSince(sample.date), maxGap)
            guard duration > 0 else { continue }
            measured += duration / 60
            guard let zone = zone(for: sample.bpm, maxHeartRate: maxHeartRate) else { continue }
            minutes[zone - 1] += duration / 60
        }

        let trimp = minutes.enumerated().reduce(0) { $0 + $1.element * Double($1.offset + 1) }
        return StrainScore(value: value(trimp: trimp), trimp: trimp, minutesInZones: minutes, minutesMeasured: measured)
    }

    /// TRIMP on the 0...21 scale, to one decimal.
    static func value(trimp: Double) -> Double {
        (21 * (1 - exp(-trimp / scale)) * 10).rounded() / 10
    }

    /// 1...5, or nil below 50 % of max heart rate.
    static func zone(for bpm: Double, maxHeartRate: Double) -> Int? {
        let fraction = bpm / maxHeartRate
        switch fraction {
        case ..<0.5: return nil
        case ..<0.6: return 1
        case ..<0.7: return 2
        case ..<0.8: return 3
        case ..<0.9: return 4
        default: return 5
        }
    }
}

extension HRVSample {
    /// Fills in `heartRate` for readings that lack it: the average of the heart
    /// rate samples from 1 minute before the reading starts to 1 minute after
    /// it ends. Apple Watch samples heart rate every few minutes at rest, so
    /// the window has to cover the whole reading to catch one.
    public static func attachingHeartRate(
        to readings: [HRVSample],
        from heartRate: [HeartRateSample],
        before: TimeInterval = 60,
        after: TimeInterval = 60
    ) -> [HRVSample] {
        let sorted = heartRate.sorted { $0.date < $1.date }
        let dates = sorted.map(\.date)
        return readings.map { reading in
            guard reading.heartRate == nil else { return reading }
            let start = reading.date.addingTimeInterval(-before)
            let end = reading.end.addingTimeInterval(after)
            // Binary search for the first sample at or after `start`.
            var low = 0, high = dates.count
            while low < high {
                let mid = (low + high) / 2
                if dates[mid] < start { low = mid + 1 } else { high = mid }
            }
            var total = 0.0, count = 0
            var index = low
            while index < sorted.count, sorted[index].date <= end {
                total += sorted[index].bpm
                count += 1
                index += 1
            }
            guard count > 0 else { return reading }
            return HRVSample(date: reading.date, sdnnMs: reading.sdnnMs, heartRate: total / Double(count),
                             duration: reading.duration)
        }
    }

    /// The time ranges `attachingHeartRate` looks at, merged where they overlap,
    /// so HealthKit only has to return heart rate around readings instead of
    /// every sample over 30 days (tens of thousands after workouts).
    public static func heartRateWindows(
        for readings: [HRVSample],
        before: TimeInterval = 60,
        after: TimeInterval = 60
    ) -> [DateInterval] {
        var windows: [DateInterval] = []
        for reading in readings.filter({ $0.heartRate == nil }).sorted(by: { $0.date < $1.date }) {
            let start = reading.date.addingTimeInterval(-before)
            let end = reading.end.addingTimeInterval(after)
            if let last = windows.last, start <= last.end {
                windows[windows.count - 1] = DateInterval(start: last.start, end: max(last.end, end))
            } else {
                windows.append(DateInterval(start: start, end: end))
            }
        }
        return windows
    }

    /// The reading closest in time to `date`, if one is within `window`.
    public static func nearest(to date: Date, in readings: [HRVSample], within window: TimeInterval) -> HRVSample? {
        let distance = { (reading: HRVSample) in abs(reading.date.timeIntervalSince(date)) }
        guard let nearest = readings.filter({ $0.sdnnMs > 0 }).min(by: { distance($0) < distance($1) }),
              distance(nearest) <= window else { return nil }
        return nearest
    }
}
