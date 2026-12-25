import Foundation
import StressCore

enum AppGroup {
    /// Set once in project.yml (APP_GROUP_ID) and read from Info.plist, so it
    /// always matches the Watch app and widget entitlements.
    static let id = Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String
        ?? "group.io.github.bohanren2004.stressmonitor"
}

enum SyncKey {
    static let baselineTransfer = "baselineTransfer"
    /// Watch to iPhone: whether the Watch sends high-stress alerts itself.
    static let watchSendsHighStress = "watchSendsHighStress"
}

/// App Group storage shared by the Watch app and its complication.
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

    /// The latest 30-day baseline received from the iPhone.
    static var baselineTransfer: BaselineTransfer? {
        get { read(BaselineTransfer.self, key: baselineKey) }
        set { write(newValue, key: baselineKey) }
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
