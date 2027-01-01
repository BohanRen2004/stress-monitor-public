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

/// All the sleep that belongs to one day. The times describe the main sleep,
/// the durations count naps and split sleep too, like the Health app's total.
public struct SleepNight: Sendable, Equatable {
    /// Start of the first and end of the last asleep segment of the main sleep.
    public let start: Date
    public let end: Date
    public let asleep: TimeInterval
    public let deep: TimeInterval
    public let rem: TimeInterval
    public let core: TimeInterval
    public let awake: TimeInterval
    /// The day's other sleeps, oldest first.
    public var others: [DateInterval] = []

    /// The main sleep and the others, oldest first.
    public var stretches: [DateInterval] {
        (others + [DateInterval(start: start, end: max(start, end))]).sorted { $0.start < $1.start }
    }

    /// Share of the time between falling asleep and waking up actually spent asleep.
    public var efficiency: Double {
        let span = stretches.reduce(0) { $0 + $1.duration }
        return span > 0 ? min(asleep / span, 1) : 0
    }

    public var hasStages: Bool { deep + rem + core > 0 }

    /// Sleep recorded without stages, next to sleep that has them.
    public var unstaged: TimeInterval { max(0, asleep - deep - rem - core) }

    /// Only a short sleep the evening before `day`, not the night itself.
    /// Until that night is over, you still live on the sleep before it.
    func isOnlyADoze(before day: Date) -> Bool {
        end <= day && asleep < SleepSchedule.mainSleepMinimum
    }
}

public enum SleepAnalyzer {
    /// Asleep segments further apart than this belong to separate sleeps.
    static let sessionGap: TimeInterval = 3 * 3600

    /// From this hour on, falling asleep belongs to the next day.
    static let eveningHour = 18

    /// The sleep that belongs to `day`, normally the night you woke up from
    /// that morning. A sleep that began at 18:00 or later belongs to the next
    /// day, any other to the day it ended on. Whole sleeps are assigned, never
    /// single segments: a nap until 18:05 must not leave its last minutes to
    /// the next day.
    ///
    /// The longest stretch without a gap of 3 hours or more is the main sleep
    /// and gives `start` and `end`, so a nap can't stretch the overnight HRV
    /// window. The durations add up every sleep of the day.
    public static func night(endingOn day: Date, segments: [SleepSegment], calendar: Calendar = .current) -> SleepNight? {
        let startOfDay = calendar.startOfDay(for: day)
        // Nothing further away can belong to `day`.
        let reach = startOfDay.addingTimeInterval(-36 * 3600)..<startOfDay.addingTimeInterval(60 * 3600)
        let nearby = segments.filter { $0.end > reach.lowerBound && $0.start < reach.upperBound }
        let trusted = trustedAsleep(nearby)
        let stretches = merged(trusted.map { DateInterval(start: $0.start, end: $0.end) }, bridging: wakeUpBridge)
            .filter { Self.day(of: $0, calendar: calendar) == startOfDay }
        let asleep = trusted.filter { segment in
            stretches.contains { $0.start <= segment.start && $0.end >= segment.end }
        }

        let sessions = sleeps(asleep)
        guard let main = sessions.max(by: { union($0) < union($1) }) else { return nil }
        func span(_ session: [SleepSegment]) -> DateInterval {
            DateInterval(start: session.map(\.start).min()!, end: session.map(\.end).max()!)
        }
        let mainSpan = span(main)
        let spans = sessions.map(span)
        let awake = nearby.filter { segment in
            segment.stage == .awake && segment.duration > 0
                && spans.contains { segment.end > $0.start && segment.start < $0.end }
        }

        func total(_ stage: SleepStage) -> TimeInterval {
            union(asleep.filter { $0.stage == stage })
        }

        return SleepNight(
            start: mainSpan.start,
            end: mainSpan.end,
            asleep: union(asleep),
            deep: total(.deep),
            rem: total(.rem),
            core: total(.core),
            awake: union(awake),
            others: spans.filter { $0 != mainSpan }
        )
    }

    /// The start of the day a whole sleep belongs to, see `night`.
    static func day(of sleep: DateInterval, calendar: Calendar) -> Date {
        let startDay = calendar.startOfDay(for: sleep.start)
        let endDay = calendar.startOfDay(for: sleep.end)
        // Built from the calendar, not fixed hours, so DST days keep 18:00.
        guard calendar.component(.hour, from: sleep.start) >= eveningHour,
              let next = calendar.date(byAdding: .day, value: 1, to: startDay) else { return endDay }
        return max(endDay, next)
    }

    /// The sleep you are living on: today's, or until then the one that ended
    /// yesterday if that was less than 20 hours ago. Someone who sleeps from
    /// 5 AM to 2 PM would otherwise see no sleep all morning.
    public static func current(segments: [SleepSegment], now: Date, calendar: Calendar = .current) -> SleepNight? {
        let today = calendar.startOfDay(for: now)
        let tonight = night(endingOn: today, segments: segments, calendar: calendar)
        if let tonight, !tonight.isOnlyADoze(before: today) { return tonight }
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
              let last = night(endingOn: yesterday, segments: segments, calendar: calendar),
              now.timeIntervalSince(last.end) < DailyAnalyzer.lastSleepLimit
        else { return tonight }
        return last
    }

    /// The asleep segments to count. iPhone and Watch can both write sleep for
    /// the same time; then only the one with stages (Apple Watch) counts. That
    /// is decided sleep by sleep: one without stages that nothing else covers
    /// is a real sleep, whatever was recorded earlier that day.
    static func trustedAsleep(_ segments: [SleepSegment]) -> [SleepSegment] {
        func intervals(_ segments: [SleepSegment]) -> [DateInterval] {
            merged(segments.map { DateInterval(start: $0.start, end: $0.end) }, bridging: wakeUpBridge)
        }
        let asleep = segments.filter { $0.stage.isAsleep && $0.duration > 0 }
        let staged = asleep.filter(\.stage.hasStageDetail)
        let unstaged = asleep.filter { !$0.stage.hasStageDetail }
        guard !staged.isEmpty, !unstaged.isEmpty else { return asleep }
        let covered = intervals(staged)
        let doubles = intervals(unstaged).filter { estimate in
            covered.contains { $0.start < estimate.end && $0.end > estimate.start }
        }
        return staged + unstaged.filter { segment in
            !doubles.contains { $0.start <= segment.start && $0.end >= segment.end }
        }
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

    /// Splits asleep segments wherever there is a gap of `sessionGap` or more.
    static func sleeps(_ asleep: [SleepSegment]) -> [[SleepSegment]] {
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
        return sessions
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
        merged(trustedAsleep(segments).map { DateInterval(start: $0.start, end: $0.end) }, bridging: wakeUpBridge)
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
