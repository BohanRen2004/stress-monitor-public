import Foundation

/// Things that commonly change how well you recover overnight, logged for a
/// day in the WHOOP-journal style. The effect shows up in the next morning's
/// recovery.
public enum JournalTag: String, Codable, CaseIterable, Sendable, Identifiable {
    case alcohol
    case lateCaffeine
    case lateMeal
    case screensInBed
    case lateWorkout
    case stressfulDay
    case travel
    case feelingSick

    public var id: String { rawValue }
}

/// The tags logged for one calendar day.
public struct JournalDay: Codable, Equatable, Sendable, Identifiable {
    public var id: Date { day }
    /// Start of the day.
    public let day: Date
    public let tags: Set<JournalTag>
    /// When it was last changed, so the newer edit wins when iPhone and
    /// Watch both changed the same day.
    public let updatedAt: Date

    public init(day: Date, tags: Set<JournalTag>, updatedAt: Date) {
        self.day = day
        self.tags = tags
        self.updatedAt = updatedAt
    }
}

/// Next-morning recovery after days with a tag against days without it.
public struct TagImpact: Equatable, Sendable {
    public let tag: JournalTag
    public let recoveryWith: Double
    public let recoveryWithout: Double
    public let daysWith: Int
    public let daysWithout: Int

    /// Positive when recovery was higher after days with the tag.
    public var difference: Double { recoveryWith - recoveryWithout }
}

public enum JournalAnalyzer {
    /// Each side needs at least this many mornings before a tag is compared.
    public static let minimumDays = 3
    /// With fewer days than this a difference is shown, but only as a maybe.
    public static let daysToBeSure = 7

    /// For every tag with enough days on both sides, the average recovery the
    /// morning after a journaled day with the tag and without it, biggest
    /// difference first. Days without a journal entry are left out: nothing
    /// is known about them.
    public static func impacts(journal: [JournalDay], days: [DaySummary], calendar: Calendar = .current) -> [TagImpact] {
        let byDay = Dictionary(journal.map { (calendar.startOfDay(for: $0.day), $0.tags) }, uniquingKeysWith: { a, _ in a })

        // (tags of the evening before, recovery the morning after)
        let pairs: [(Set<JournalTag>, Double)] = days.compactMap { summary in
            guard let recovery = summary.recovery,
                  let previous = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: summary.day)),
                  let tags = byDay[previous] else { return nil }
            return (tags, Double(recovery.value))
        }

        return JournalTag.allCases.compactMap { tag -> TagImpact? in
            let with = pairs.filter { $0.0.contains(tag) }.map(\.1)
            let without = pairs.filter { !$0.0.contains(tag) }.map(\.1)
            guard with.count >= minimumDays, without.count >= minimumDays else { return nil }
            return TagImpact(
                tag: tag,
                recoveryWith: with.reduce(0, +) / Double(with.count),
                recoveryWithout: without.reduce(0, +) / Double(without.count),
                daysWith: with.count,
                daysWithout: without.count
            )
        }
        .sorted { abs($0.difference) > abs($1.difference) }
    }
}
