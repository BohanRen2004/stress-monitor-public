import AppIntents
import Foundation
import StressCore

/// The latest score the iPhone app computed, kept for Siri and Shortcuts,
/// which run without opening the app's screens.
enum LatestStress {
    private static let key = "latestPhoneSnapshot"

    static func save(_ snapshot: StressSnapshot) {
        UserDefaults.standard.set(try? JSONEncoder().encode(snapshot), forKey: key)
    }

    static func load() -> StressSnapshot? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(StressSnapshot.self, from: $0) }
    }
}

/// "Hey Siri, what's my stress in StressMonitor?"
struct CurrentStressIntent: AppIntent {
    static let title: LocalizedStringResource = "Current stress"
    static let description = IntentDescription("Says your latest estimated stress score.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let snapshot = LatestStress.load(), snapshot.isCurrent(at: .now) else {
            return .result(dialog: IntentDialog(stringLiteral: tr("There is no stress reading from today yet. Open StressMonitor to update it.")))
        }
        let time = snapshot.date.formatted(.dateTime.hour().minute().locale(L10n.locale))
        let text = tr("Your estimated stress is %@, %@, from the HRV reading at %@. Your HRV was %@ ms against a usual %@ ms.",
                      "\(snapshot.value)", tr(snapshot.level.title).lowercased(with: L10n.locale), time,
                      "\(Int(snapshot.hrvMs.rounded()))", "\(Int(snapshot.baselineHRVMs.rounded()))")
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

struct StressShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CurrentStressIntent(),
            phrases: [
                "What's my stress in \(.applicationName)",
                "Check my stress in \(.applicationName)",
                "\(.applicationName) stress",
            ],
            shortTitle: "Current stress",
            systemImageName: "waveform.path.ecg"
        )
    }
}
