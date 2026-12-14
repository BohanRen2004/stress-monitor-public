import Foundation

/// Launch arguments used by the screenshot and Simulator test workflows, for
/// example `-demo YES -tab today -scroll sleep`. Only read in DEBUG builds.
enum DemoLaunch {
    static var isEnabled: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "demo")
        #else
        false
        #endif
    }

    /// Which iPhone tab to open: today, stress or heart.
    static var tab: String? { UserDefaults.standard.string(forKey: "tab") }

    /// Opens the hidden diagnostics screen straight away (`-diagnostics YES`).
    /// With `-demo YES` it shows made-up data; without, real data.
    static var opensDiagnostics: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "diagnostics")
        #else
        false
        #endif
    }

    /// Diagnostics with made-up logs instead of HealthKit (`-demo YES -diagnostics YES`).
    static var usesDemoDiagnostics: Bool { isEnabled && opensDiagnostics }

    /// A page inside diagnostics to open on top of it: raw or callbacks.
    static var diagnosticsPage: String? { UserDefaults.standard.string(forKey: "diagnosticsPage") }

    /// Watch: which page to open, now (the default) or today.
    static var watchPage: String? { UserDefaults.standard.string(forKey: "page") }

    /// A screen to open on top. Watch: detail, breathe or mood. iPhone Stress tab: breathe.
    static var sheet: String? { UserDefaults.standard.string(forKey: "sheet") }

    /// A card to scroll to. Today tab: readiness, recovery, sleep, strain, bodyAge or trends.
    /// Stress tab: trend. Watch today page: sleep, mood, breathe or activity.
    static var scrollTarget: String? { UserDefaults.standard.string(forKey: "scroll") }

    /// Screenshot runs: the app writes `tmp/demo-ready-<screen>` once the
    /// demo content of that screen is on screen, so the workflow can wait for
    /// it instead of a fixed delay (the first launch after install is slow).
    static func markReady(_ screen: String) {
        #if DEBUG
        guard isEnabled else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("demo-ready-\(screen)")
        try? Data().write(to: url)
        #endif
    }

    /// iPhone Simulator test: writes known samples into Health, records them
    /// with diagnostics and exports the result (`-seedHealth YES`).
    static var seedsHealth: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "seedHealth")
        #else
        false
        #endif
    }

    /// Watch Simulator test: sends the demo diagnostics log to the paired
    /// iPhone as soon as the diagnostics screen opens (`-sendLog YES`).
    static var sendsLog: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "sendLog")
        #else
        false
        #endif
    }
}
