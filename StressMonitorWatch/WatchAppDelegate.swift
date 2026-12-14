import WatchKit

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    override init() {
        super.init()
        // Hidden diagnostics mode: its observers must be running as soon as
        // background delivery relaunches the app.
        DiagnosticsRecorder.shared.startIfRecording()
    }

    func applicationDidFinishLaunching() {
        // Screenshot runs use demo data and must not trigger Health prompts.
        // The Simulator sync test still needs WatchConnectivity.
        if DemoLaunch.isEnabled {
            if DemoLaunch.sendsLog { PhoneSync.shared.activate() }
            return
        }
        PhoneSync.shared.activate()
        // A new HRV reading is the main reason to refresh. HealthKit background
        // delivery relaunches the app and expects the observer query to be set
        // up again right away. Before the user has granted access it cannot
        // run; the first refresh starts it instead.
        Task { @MainActor in
            let needsRequest = await HealthKitService.shared.needsAuthorizationRequest()
            if !needsRequest {
                WatchModel.shared.startObservingHealth()
            }
        }
        scheduleNextRefresh()
    }

    func applicationDidBecomeActive() {
        // Each background refresh schedules the next one. If watchOS ends one
        // early that chain breaks, so start it again whenever the app is opened.
        guard !DemoLaunch.isEnabled else { return }
        scheduleNextRefresh()
    }

    /// A background wake-up every 15 minutes (watchOS allows about four an hour
    /// for an app on the watch face) keeps the complication honest (a reading
    /// turning stale, the day rolling over) if no new HRV arrives. watchOS may
    /// run it later than asked.
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            switch task {
            case let refresh as WKApplicationRefreshBackgroundTask:
                Task { @MainActor in
                    await WatchModel.shared.refresh(interactive: false)
                    self.scheduleNextRefresh()
                    refresh.setTaskCompletedWithSnapshot(false)
                }
            default:
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }

    private func scheduleNextRefresh() {
        WKApplication.shared().scheduleBackgroundRefresh(
            withPreferredDate: .now.addingTimeInterval(15 * 60),
            userInfo: nil
        ) { _ in }
    }
}
