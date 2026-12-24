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

    /// Which iPhone tab to open: today, stress, trends, heart or settings.
    static var tab: String? { UserDefaults.standard.string(forKey: "tab") }

    /// Shows a page of the first-launch introduction, 1 to 3 (`-demo YES -welcome 1`).
    static var welcomePage: Int? {
        guard isEnabled else { return nil }
        let page = UserDefaults.standard.integer(forKey: "welcome")
        return page > 0 ? page : nil
    }

    /// Demo data in a special state: nodata (nothing in Health) or stale (last
    /// reading over 4 hours old).
    static var state: String? { UserDefaults.standard.string(forKey: "state") }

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
    /// Trends tab: days, which opens the last 7 days.
    static var sheet: String? { UserDefaults.standard.string(forKey: "sheet") }

    /// A card to scroll to. Today tab: readiness, recovery, sleep, vitals, strain, bodyAge or trends.
    /// Stress tab: summary, trend or reading. Trends tab: days, hours, levels or heart. Watch today page: sleep, mood, breathe or activity.
    static var scrollTarget: String? { UserDefaults.standard.string(forKey: "scroll") }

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
