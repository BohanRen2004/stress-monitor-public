import SwiftUI

@main
struct StressMonitorWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    /// Re-checks Health every 5 minutes while the app is on screen; watchOS 27
    /// writes HRV in back-to-back 5-minute windows.
    @State private var foregroundRefresh: Task<Void, Never>?

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environment(WatchModel.shared)
                .onChange(of: scenePhase) { _, phase in
                    foregroundRefresh?.cancel()
                    foregroundRefresh = nil
                    // Raising the wrist re-checks Health, at most every 5 minutes.
                    guard phase == .active, !DemoLaunch.isEnabled else { return }
                    foregroundRefresh = Task {
                        await WatchModel.shared.refresh()
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .seconds(5 * 60))
                            guard !Task.isCancelled else { break }
                            await WatchModel.shared.refresh()
                        }
                    }
                }
        }
    }
}
