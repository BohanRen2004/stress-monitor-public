import Foundation

/// How the wearer says they feel, from 1 (rough) to 5 (great).
public enum Mood: Int, Codable, CaseIterable, Sendable, Identifiable {
    case rough = 1
    case low
    case okay
    case good
    case great

    public var id: Int { rawValue }
}

/// One "how do you feel?" check-in.
public struct MoodEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: Date { date }
    public let date: Date
    public let mood: Mood
    /// The stress score shown when it was logged, so the estimate and the
    /// feeling can be compared later. Nil when there was no score.
    public let stress: Int?

    public init(date: Date, mood: Mood, stress: Int?) {
        self.date = date
        self.mood = mood
        self.stress = stress
    }
}

/// One paced-breathing exercise.
public struct BreathingSession: Codable, Equatable, Sendable, Identifiable {
    public var id: Date { date }
    public let date: Date
    public let seconds: TimeInterval

    public init(date: Date, seconds: TimeInterval) {
        self.date = date
        self.seconds = seconds
    }
}

/// Check-ins and breathing sessions. The iPhone and the Watch each keep one
/// and send new entries to the other, so merging must be safe to repeat and
/// independent of arrival order.
public struct WellbeingRecord: Codable, Equatable, Sendable {
    public private(set) var moods: [MoodEntry]
    public private(set) var breathing: [BreathingSession]
    /// Journal tags, one entry per day.
    public private(set) var journal: [JournalDay] = []

    private enum CodingKeys: String, CodingKey { case moods, breathing, journal }

    /// Records saved before the journal existed have no `journal` key.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        moods = try container.decode([MoodEntry].self, forKey: .moods)
        breathing = try container.decode([BreathingSession].self, forKey: .breathing)
        journal = try container.decodeIfPresent([JournalDay].self, forKey: .journal) ?? []
    }

    /// Sessions shorter than this (stopped right after starting) are not kept.
    public static let minimumBreathing: TimeInterval = 10

    public init(moods: [MoodEntry] = [], breathing: [BreathingSession] = [], journal: [JournalDay] = []) {
        self.moods = []
        self.breathing = []
        merge(WellbeingRecord(sortedMoods: moods, breathing: breathing, journal: journal))
    }

    private init(sortedMoods: [MoodEntry], breathing: [BreathingSession], journal: [JournalDay] = []) {
        self.moods = sortedMoods
        self.breathing = breathing
        self.journal = journal
    }

    /// Sets the tags for the day containing `day`, replacing what was there.
    public mutating func setTags(_ tags: Set<JournalTag>, on day: Date, at time: Date, calendar: Calendar = .current) {
        merge(WellbeingRecord(sortedMoods: [], breathing: [],
                              journal: [JournalDay(day: calendar.startOfDay(for: day), tags: tags, updatedAt: time)]))
    }

    public func tags(on day: Date, calendar: Calendar = .current) -> Set<JournalTag> {
        journal.first { calendar.isDate($0.day, inSameDayAs: day) }?.tags ?? []
    }

    /// Adds a session; returns false (and keeps nothing) when it is too short.
    @discardableResult
    public mutating func add(_ session: BreathingSession) -> Bool {
        guard session.seconds >= Self.minimumBreathing else { return false }
        merge(WellbeingRecord(sortedMoods: [], breathing: [session]))
        return true
    }

    public mutating func add(_ entry: MoodEntry) {
        merge(WellbeingRecord(sortedMoods: [entry], breathing: []))
    }

    /// Adds what `other` has and this record lacks. An entry is identified by
    /// its time, so one delivered twice is kept once; the result is sorted.
    public mutating func merge(_ other: WellbeingRecord) {
        var knownMoods = Set(moods.map(\.date))
        for entry in other.moods where knownMoods.insert(entry.date).inserted {
            moods.append(entry)
        }
        var knownBreathing = Set(breathing.map(\.date))
        for session in other.breathing
        where session.seconds >= Self.minimumBreathing && knownBreathing.insert(session.date).inserted {
            breathing.append(session)
        }
        // One entry per day; the later edit wins, whichever device made it.
        for entry in other.journal {
            if let index = journal.firstIndex(where: { $0.day == entry.day }) {
                if entry.updatedAt > journal[index].updatedAt { journal[index] = entry }
            } else {
                journal.append(entry)
            }
        }
        moods.sort { $0.date < $1.date }
        breathing.sort { $0.date < $1.date }
        journal.sort { $0.day < $1.day }
    }

    /// Drops entries older than `date`.
    public mutating func prune(before date: Date) {
        moods.removeAll { $0.date < date }
        breathing.removeAll { $0.date < date }
        journal.removeAll { $0.day < date }
    }

    public func moods(on day: Date, calendar: Calendar = .current) -> [MoodEntry] {
        moods.filter { calendar.isDate($0.date, inSameDayAs: day) }
    }

    public func breathingSeconds(on day: Date, calendar: Calendar = .current) -> TimeInterval {
        breathing.filter { calendar.isDate($0.date, inSameDayAs: day) }.reduce(0) { $0 + $1.seconds }
    }
}

// MARK: - How the estimate compares with how you felt

/// The average stress score logged with one mood.
public struct MoodStress: Equatable, Sendable {
    public let mood: Mood
    public let averageStress: Double
    public let count: Int
}

/// Check-ins that carry a stress score, grouped by mood: does the estimate
/// tend to be higher when the wearer says they feel worse?
public struct MoodStressInsight: Equatable, Sendable {
    /// Moods with at least one scored check-in, best mood first.
    public let rows: [MoodStress]
    /// How many check-ins with a score went into it.
    public let scoredCheckIns: Int
    /// True when the estimate averages at least `clearGap` points higher on
    /// "down"/"rough" check-ins than on "good"/"great" ones, false when it
    /// does not, nil while either side has fewer than two check-ins.
    public let tracksFeeling: Bool?

    /// Below this many scored check-ins there is nothing worth showing.
    public static let minimumCheckIns = 5
    public static let clearGap: Double = 10

    public var isReady: Bool { scoredCheckIns >= Self.minimumCheckIns }
}

extension WellbeingRecord {
    /// Compares the stress estimate with the feeling over check-ins since `start`.
    public func moodStressInsight(since start: Date) -> MoodStressInsight {
        let scored = moods.filter { $0.date >= start && $0.stress != nil }
        let rows: [MoodStress] = Mood.allCases.reversed().compactMap { mood in
            let values = scored.filter { $0.mood == mood }.compactMap(\.stress)
            guard !values.isEmpty else { return nil }
            return MoodStress(mood: mood, averageStress: Double(values.reduce(0, +)) / Double(values.count), count: values.count)
        }

        func average(_ group: Set<Mood>) -> (mean: Double, count: Int) {
            let values = scored.filter { group.contains($0.mood) }.compactMap(\.stress)
            guard !values.isEmpty else { return (0, 0) }
            return (Double(values.reduce(0, +)) / Double(values.count), values.count)
        }
        let worse = average([.rough, .low])
        let better = average([.good, .great])
        let tracks: Bool? = worse.count >= 2 && better.count >= 2
            ? worse.mean - better.mean >= MoodStressInsight.clearGap
            : nil

        return MoodStressInsight(rows: rows, scoredCheckIns: scored.count, tracksFeeling: tracks)
    }
}
