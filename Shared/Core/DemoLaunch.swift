import Foundation

/// Launch arguments used by the screenshot and Simulator test workflows, for
/// example `-demo YES -tab body -screen sleep`. Only read in DEBUG builds.
enum DemoLaunch {
    static var isEnabled: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "demo")
        #else
        false
        #endif
    }

    /// Which iPhone tab to open: today, trends or body. `settings` opens the
    /// settings on their own, without the tabs.
    static var tab: String? { UserDefaults.standard.string(forKey: "tab") }

    /// iPhone: a screen to open on top of the tab, by its `Screen` name
    /// (`-demo YES -tab body -screen sleep`).
    static var screen: String? { UserDefaults.standard.string(forKey: "screen") }

    /// Shows a page of the first-launch introduction, 1 to 3 (`-demo YES -welcome 1`).
    static var welcomePage: Int? {
        guard isEnabled else { return nil }
        let page = UserDefaults.standard.integer(forKey: "welcome")
        return page > 0 ? page : nil
    }

    /// iPhone: a message to send as soon as the talk screen opens
    /// (`-demo YES -screen talk -say <message>`).
    static var talkMessage: String? { isEnabled ? UserDefaults.standard.string(forKey: "say") : nil }

    /// Demo data in a special state: nodata (nothing in Health), stale (last
    /// reading over 4 hours old), calm or moderate. For recovery: push (well
    /// rested), rest (still recovering) or done (already ran today). `noon` makes the activity
    /// screen think it is 12 o'clock.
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

    /// iPhone: which day the day screen opens on, counted back from today
    /// (`-demo YES -screen day -day 2`).
    static var daysAgo: Int? {
        guard isEnabled else { return nil }
        let days = UserDefaults.standard.integer(forKey: "day")
        return days > 0 ? days : nil
    }

    /// Watch: which page to open, now (the default), recovery or today.
    static var watchPage: String? { UserDefaults.standard.string(forKey: "page") }

    /// Watch: a screen to open on top: detail, hrv, plan, measure, breathe or mood.
    static var sheet: String? { UserDefaults.standard.string(forKey: "sheet") }

    /// Where to scroll to, in the Watch's second page (activity), its detail
    /// screen (trend) and the diagnostics screens.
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
