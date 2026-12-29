import AppIntents
import Foundation
import StressCore

/// "Hey Siri, what's my stress in Phewy?"
struct CurrentStressIntent: AppIntent {
    static let title: LocalizedStringResource = "Current stress"
    static let description = IntentDescription("Says your latest estimated stress score.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let snapshot = SharedStore.snapshot, snapshot.isCurrent(at: .now) else {
            return .result(dialog: IntentDialog(stringLiteral: tr("There’s no stress reading yet today. Open Phewy to check again.")))
        }
        let time = snapshot.date.formatted(.dateTime.hour().minute().locale(L10n.locale))
        let text = tr("Your estimated stress is %@ out of 100, which is %@. That’s from your reading at %@, when your HRV was %@ ms. Your usual is %@ ms.",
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
