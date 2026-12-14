import Foundation
import Observation
import StressCore
import SwiftUI
import WatchConnectivity

/// A weather scale rather than faces, so it reads at a glance on a small screen.
extension Mood {
    var title: String {
        switch self {
        case .great: tr("Great")
        case .good: tr("Good")
        case .okay: tr("Okay")
        case .low: tr("Down")
        case .rough: tr("Rough")
        }
    }

    var systemImage: String {
        switch self {
        case .great: "sun.max.fill"
        case .good: "cloud.sun.fill"
        case .okay: "cloud.fill"
        case .low: "cloud.drizzle.fill"
        case .rough: "cloud.bolt.rain.fill"
        }
    }

    var tint: Color {
        switch self {
        case .great: Palette.good
        case .good: Palette.calm
        case .okay: Palette.strain
        case .low: Palette.fair
        case .rough: Palette.poor
        }
    }
}

extension JournalTag {
    var title: String {
        switch self {
        case .alcohol: tr("Alcohol")
        case .lateCaffeine: tr("Caffeine after 2 PM")
        case .lateMeal: tr("Late meal")
        case .screensInBed: tr("Screens in bed")
        case .lateWorkout: tr("Late workout")
        case .stressfulDay: tr("Stressful day")
        case .travel: tr("Travel")
        case .feelingSick: tr("Feeling sick")
        }
    }

    var systemImage: String {
        switch self {
        case .alcohol: "wineglass"
        case .lateCaffeine: "cup.and.saucer"
        case .lateMeal: "fork.knife"
        case .screensInBed: "iphone"
        case .lateWorkout: "figure.run"
        case .stressfulDay: "briefcase"
        case .travel: "airplane"
        case .feelingSick: "thermometer.medium"
        }
    }
}

/// Mood check-ins and breathing sessions, logged on the Watch or the iPhone.
/// Each device keeps 30 days and sends every new entry to the other with
/// WatchConnectivity user-info transfers, which are queued and delivered even
/// if the other app is not running. Nothing is written to Health.
@MainActor
@Observable
final class WellbeingLog {
    static let shared = WellbeingLog()

    private(set) var record = WellbeingRecord()
    /// Demo entries are never saved or sent.
    private var isDemo = false

    private let defaults = UserDefaults.standard
    private let storageKey = "wellbeing.record"
    private let keep: TimeInterval = 30 * 24 * 3600

    private init() {
        if let data = defaults.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(WellbeingRecord.self, from: data) {
            record = saved
        }
    }

    func moodEntries(on day: Date) -> [MoodEntry] {
        record.moods(on: day)
    }

    func breathingSeconds(on day: Date) -> TimeInterval {
        record.breathingSeconds(on: day)
    }

    /// How the stress estimate compared with the feeling over the last 30 days.
    func insight(now: Date = .now) -> MoodStressInsight {
        record.moodStressInsight(since: now.addingTimeInterval(-keep))
    }

    func tags(on day: Date) -> Set<JournalTag> {
        record.tags(on: day)
    }

    func toggle(_ tag: JournalTag, on day: Date) {
        var tags = record.tags(on: day)
        if tags.contains(tag) { tags.remove(tag) } else { tags.insert(tag) }
        record.setTags(tags, on: day, at: .now)
        save()
        if let entry = record.journal.first(where: { Calendar.current.isDate($0.day, inSameDayAs: day) }) {
            share(WellbeingRecord(journal: [entry]))
        }
    }

    func log(_ mood: Mood, stress: Int?, at date: Date = .now) {
        let entry = MoodEntry(date: date, mood: mood, stress: stress)
        record.add(entry)
        save()
        share(WellbeingRecord(moods: [entry]))
    }

    func logBreathing(seconds: TimeInterval, at date: Date = .now) {
        let session = BreathingSession(date: date, seconds: seconds)
        guard record.add(session) else { return }
        save()
        share(WellbeingRecord(breathing: [session]))
    }

    #if DEBUG
    /// Demo journal for the Today tab: alcohol or a late meal before the
    /// weakest recoveries, so the impact card has something to show.
    func loadDemoJournal(days: [DaySummary]) {
        isDemo = true
        let calendar = Calendar.current
        let scored = days.dropLast().filter { $0.recovery != nil }.sorted { $0.recovery!.value < $1.recovery!.value }
        var journal: [JournalDay] = []
        for (rank, summary) in scored.enumerated() {
            guard let evening = calendar.date(byAdding: .day, value: -1, to: summary.day) else { continue }
            var tags: Set<JournalTag> = []
            if rank < 4 { tags.insert(.alcohol) }
            if rank % 3 == 0 { tags.insert(.lateMeal) }
            if rank >= scored.count - 3 { tags.insert(.lateWorkout) }
            journal.append(JournalDay(day: evening, tags: tags, updatedAt: evening))
        }
        if let today = days.last?.day {
            journal.append(JournalDay(day: today, tags: [.lateCaffeine], updatedAt: today))
        }
        record = WellbeingRecord(moods: record.moods, breathing: record.breathing, journal: journal)
    }

    func loadDemo(now: Date) {
        isDemo = true
        // Two weeks of earlier check-ins, so the comparison card has something to show.
        let day: TimeInterval = 24 * 3600
        let raw: [(Int, Mood, Int)] = [
            (1, .good, 34), (2, .great, 22), (3, .low, 63), (4, .okay, 45), (5, .rough, 78),
            (6, .good, 38), (8, .low, 58), (9, .great, 26), (11, .rough, 71), (12, .okay, 49),
        ]
        let history = raw.map { daysAgo, mood, stress in
            MoodEntry(date: now.addingTimeInterval(-Double(daysAgo) * day - 3 * 3600), mood: mood, stress: stress)
        }
        record = WellbeingRecord(
            moods: history + [
                MoodEntry(date: now.addingTimeInterval(-8.5 * 3600), mood: .good, stress: 31),
                MoodEntry(date: now.addingTimeInterval(-5 * 3600), mood: .okay, stress: 48),
                MoodEntry(date: now.addingTimeInterval(-1.5 * 3600), mood: .low, stress: 71),
            ],
            breathing: [
                BreathingSession(date: now.addingTimeInterval(-3 * 3600), seconds: 120),
                BreathingSession(date: now.addingTimeInterval(-50 * 60), seconds: 60),
            ],
            journal: record.journal
        )
    }
    #endif

    // MARK: - Sync between iPhone and Watch

    static let transferKey = "wellbeing"

    /// Called by each app's WatchConnectivity delegate, on any queue.
    nonisolated static func receive(_ userInfo: [String: Any]) {
        guard let data = userInfo[transferKey] as? Data,
              let incoming = try? JSONDecoder().decode(WellbeingRecord.self, from: data) else { return }
        Task { @MainActor in shared.merge(incoming) }
    }

    private func merge(_ incoming: WellbeingRecord) {
        guard !isDemo else { return }
        record.merge(incoming)
        save()
    }

    private func save() {
        guard !isDemo else { return }
        record.prune(before: Date.now.addingTimeInterval(-keep))
        defaults.set(try? JSONEncoder().encode(record), forKey: storageKey)
    }

    private func share(_ entries: WellbeingRecord) {
        guard !isDemo, WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        #if os(iOS)
        guard session.isPaired, session.isWatchAppInstalled else { return }
        #else
        guard session.isCompanionAppInstalled else { return }
        #endif
        guard let data = try? JSONEncoder().encode(entries) else { return }
        session.transferUserInfo([Self.transferKey: data])
    }
}
