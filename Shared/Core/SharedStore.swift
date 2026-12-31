import Foundation
import StressCore
import WidgetKit

enum AppGroup {
    /// Set once in project.yml (APP_GROUP_ID) and read from Info.plist, so it
    /// always matches the Watch app and widget entitlements.
    static let id = Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String
        ?? "group.com.bohanren2004.stressmonitor"
}

enum SyncKey {
    static let baselineTransfer = "baselineTransfer"
    static let recoveryHistory = "recoveryHistory"
    /// Watch to iPhone: whether the Watch sends high-stress alerts itself.
    static let watchSendsHighStress = "watchSendsHighStress"
}

/// App Group storage shared by an app and its widgets: on the Watch by the
/// Watch app and its complication, on the iPhone by the app, Siri and the
/// iPhone widgets. The two devices do not see each other's.
enum SharedStore {
    private static let snapshotKey = "latestSnapshot"
    private static let baselineKey = "baselineTransfer"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.id) ?? .standard
    }

    static var snapshot: StressSnapshot? {
        get { read(StressSnapshot.self, key: snapshotKey) }
        set { write(newValue, key: snapshotKey) }
    }

    /// Saves the newest reading for the widgets. Reloading them spends a daily
    /// budget, so it only happens when what they show has changed.
    static func publish(_ analysis: StressAnalysis) {
        guard let score = analysis.current, let baseline = analysis.baseline else { return }
        let new = StressSnapshot(score: score, baseline: baseline)
        guard new != snapshot else { return }
        snapshot = new
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The latest 30-day baseline received from the iPhone.
    static var baselineTransfer: BaselineTransfer? {
        get { read(BaselineTransfer.self, key: baselineKey) }
        set { write(newValue, key: baselineKey) }
    }

    /// What the Watch needs from the iPhone for recovery.
    static var recoveryHistory: RecoveryHistory? {
        get { read(RecoveryHistory.self, key: SyncKey.recoveryHistory) }
        set { write(newValue, key: SyncKey.recoveryHistory) }
    }

    private static func read<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func write<T: Encodable>(_ value: T?, key: String) {
        guard let value, let data = try? JSONEncoder().encode(value) else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(data, forKey: key)
    }
}
