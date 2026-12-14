import Foundation

public enum SleepStage: String, Sendable, Codable {
    case inBed
    case awake
    case core
    case deep
    case rem
    /// Asleep, but the source did not record stages (older watches, other apps).
    case asleepUnspecified

    public var isAsleep: Bool {
        switch self {
        case .core, .deep, .rem, .asleepUnspecified: true
        case .inBed, .awake: false
        }
    }

    var hasStageDetail: Bool {
        switch self {
        case .core, .deep, .rem: true
        default: false
        }
    }
}

public struct SleepSegment: Sendable, Equatable {
    public let start: Date
    public let end: Date
    public let stage: SleepStage

    public init(start: Date, end: Date, stage: SleepStage) {
        self.start = start
        self.end = end
        self.stage = stage
    }

    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

/// One main sleep period.
public struct SleepNight: Sendable, Equatable {
    /// Start of the first and end of the last asleep segment.
    public let start: Date
    public let end: Date
    public let asleep: TimeInterval
    public let deep: TimeInterval
    public let rem: TimeInterval
    public let core: TimeInterval
    public let awake: TimeInterval

    /// Share of the time between falling asleep and waking up actually spent asleep.
    public var efficiency: Double {
        let span = end.timeIntervalSince(start)
        return span > 0 ? min(asleep / span, 1) : 0
    }

    public var hasStages: Bool { deep + rem + core > 0 }
}

public enum SleepAnalyzer {
    /// Asleep segments further apart than this belong to separate sleeps.
    static let sessionGap: TimeInterval = 3 * 3600

    /// The main sleep that ends on `day`: of the asleep segments ending
    /// between 18:00 the evening before and 18:00 on `day` (so a night belongs
    /// to the morning you wake up), the longest stretch without a gap of 3
    /// hours or more. Naps and an early-evening doze are left out, so they
    /// can't stretch the night or its overnight HRV window.
    public static func night(endingOn day: Date, segments: [SleepSegment], calendar: Calendar = .current) -> SleepNight? {
        let startOfDay = calendar.startOfDay(for: day)
        // Built from the calendar, not fixed hours, so DST days keep 18:00.
        guard let evening = calendar.date(byAdding: .day, value: -1, to: startOfDay),
              let windowStart = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: evening),
              let windowEnd = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: startOfDay)
        else { return nil }
        let window = windowStart..<windowEnd
        let inWindow = segments.filter { window.contains($0.end) && $0.duration > 0 }

        // iPhone and Watch can both write sleep for the same night. When any
        // source recorded stages (Apple Watch), trust only those segments.
        let staged = inWindow.filter { $0.stage.hasStageDetail }
        let candidates = staged.isEmpty
            ? inWindow.filter { $0.stage == .asleepUnspecified || $0.stage == .awake }
            : inWindow.filter { $0.stage.hasStageDetail || $0.stage == .awake }

        guard let session = mainSession(candidates.filter(\.stage.isAsleep)) else { return nil }
        let start = session.map(\.start).min()!
        let end = session.map(\.end).max()!
        let asleepSegments = session
        let chosen = session + candidates.filter { $0.stage == .awake && $0.end > start && $0.start < end }

        func total(_ stage: SleepStage) -> TimeInterval {
            union(chosen.filter { $0.stage == stage })
        }

        return SleepNight(
            start: start,
            end: end,
            asleep: union(asleepSegments),
            deep: total(.deep),
            rem: total(.rem),
            core: total(.core),
            awake: total(.awake)
        )
    }

    /// Personal sleep need: the median of recent nights, kept between 7 and 9
    /// hours; 8 hours until there are at least 3 nights.
    public static func sleepNeed(recentNights: [SleepNight]) -> TimeInterval {
        guard recentNights.count >= 3, let median = Statistics.median(recentNights.map(\.asleep)) else {
            return 8 * 3600
        }
        return min(max(median, 7 * 3600), 9 * 3600)
    }

    /// Asleep time relative to need, 0...1.
    public static func performance(_ night: SleepNight, need: TimeInterval) -> Double {
        need > 0 ? min(night.asleep / need, 1) : 0
    }

    /// Hours missed against `need`, summed over `nights` (usually the last 7).
    public static func debt(nights: [SleepNight], need: TimeInterval) -> TimeInterval {
        nights.reduce(0) { $0 + max(0, need - $1.asleep) }
    }

    /// Splits asleep segments wherever there is a gap of `sessionGap` or more
    /// and returns the stretch with the most sleep.
    static func mainSession(_ asleep: [SleepSegment]) -> [SleepSegment]? {
        var sessions: [[SleepSegment]] = []
        var currentEnd: Date?
        for segment in asleep.sorted(by: { $0.start < $1.start }) {
            if let end = currentEnd, segment.start.timeIntervalSince(end) < sessionGap {
                sessions[sessions.count - 1].append(segment)
                currentEnd = max(end, segment.end)
            } else {
                sessions.append([segment])
                currentEnd = segment.end
            }
        }
        return sessions.max { union($0) < union($1) }
    }

    // MARK: - Asleep or awake

    /// Asleep stretches closer together than this count as one sleep, so a
    /// short wake-up in the night does not turn its readings into daytime ones.
    static let wakeUpBridge: TimeInterval = 30 * 60

    /// Every stretch of sleep in `segments`, naps included, oldest first and
    /// without overlaps. Used to tell readings taken asleep from readings
    /// taken awake, whatever the time of day: someone who sleeps from 5 AM to
    /// 2 PM is asleep then, not at night.
    ///
    /// Stretches less than 30 minutes apart are joined. Where a source with
    /// sleep stages (Apple Watch) and one without cover the same time, only
    /// the staged one counts, as in `night(endingOn:segments:calendar:)`.
    public static func sleepSessions(_ segments: [SleepSegment]) -> [DateInterval] {
        let asleep = segments.filter { $0.stage.isAsleep && $0.duration > 0 }
        let staged = merged(
            asleep.filter(\.stage.hasStageDetail).map { DateInterval(start: $0.start, end: $0.end) },
            bridging: 0
        )
        let unstaged = asleep
            .filter { !$0.stage.hasStageDetail }
            .map { DateInterval(start: $0.start, end: $0.end) }
            .filter { interval in !staged.contains { $0.start < interval.end && $0.end > interval.start } }
        return merged(staged + unstaged, bridging: wakeUpBridge)
    }

    /// Splits readings into those taken awake and those taken asleep. A
    /// reading counts as asleep when at least half of it lies inside a sleep
    /// session. Without sleep data every reading counts as awake.
    public static func split(
        _ readings: [HRVSample],
        sessions: [DateInterval]
    ) -> (awake: [HRVSample], asleep: [HRVSample]) {
        guard !sessions.isEmpty else { return (readings, []) }
        var awake: [HRVSample] = []
        var asleep: [HRVSample] = []
        for reading in readings {
            if isAsleep(reading, sessions: sessions) {
                asleep.append(reading)
            } else {
                awake.append(reading)
            }
        }
        return (awake, asleep)
    }

    /// - Parameter sessions: From `sleepSessions`: sorted, without overlaps.
    static func isAsleep(_ reading: HRVSample, sessions: [DateInterval]) -> Bool {
        // Binary search for the first session that ends after the reading starts.
        var low = 0, high = sessions.count
        while low < high {
            let mid = (low + high) / 2
            if sessions[mid].end <= reading.date { low = mid + 1 } else { high = mid }
        }
        guard reading.duration > 0 else {
            return low < sessions.count && sessions[low].start <= reading.date
        }
        var overlap: TimeInterval = 0
        var index = low
        while index < sessions.count, sessions[index].start < reading.end {
            let start = max(sessions[index].start, reading.date)
            let end = min(sessions[index].end, reading.end)
            overlap += max(0, end.timeIntervalSince(start))
            index += 1
        }
        return overlap >= reading.duration / 2
    }

    /// Joins intervals that overlap or lie no more than `gap` apart.
    static func merged(_ intervals: [DateInterval], bridging gap: TimeInterval) -> [DateInterval] {
        var result: [DateInterval] = []
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            if let last = result.last, interval.start.timeIntervalSince(last.end) <= gap {
                result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                result.append(interval)
            }
        }
        return result
    }

    /// Total time covered by the segments, counting overlaps once.
    static func union(_ segments: [SleepSegment]) -> TimeInterval {
        let sorted = segments.sorted { $0.start < $1.start }
        var total: TimeInterval = 0
        var current: (start: Date, end: Date)?
        for segment in sorted {
            if let open = current, segment.start <= open.end {
                current = (open.start, max(open.end, segment.end))
            } else {
                if let open = current { total += open.end.timeIntervalSince(open.start) }
                current = (segment.start, segment.end)
            }
        }
        if let open = current { total += open.end.timeIntervalSince(open.start) }
        return total
    }
}
