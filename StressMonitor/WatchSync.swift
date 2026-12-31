import Foundation
import StressCore
import WatchConnectivity

/// Sends what the iPhone knows about the last weeks to the Watch app, whose own
/// Health store only keeps recent data: the 30-day stress baseline and the
/// history recovery needs. Uses the application context, so only the latest of
/// each is delivered and it arrives even if the Watch app is closed.
final class WatchSync: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchSync()

    /// Not yet delivered: the session was still activating or the Watch app
    /// was not installed. Only touched on the main queue.
    private var pending: [String: Data] = [:]

    override private init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @MainActor
    func send(_ transfer: BaselineTransfer) { send(transfer, key: SyncKey.baselineTransfer) }
    @MainActor
    func send(_ history: RecoveryHistory) { send(history, key: SyncKey.recoveryHistory) }

    @MainActor
    private func send(_ value: some Encodable, key: String) {
        guard WCSession.isSupported(), let data = try? JSONEncoder().encode(value) else { return }
        pending[key] = data
        deliver()
    }

    /// Call on the main queue. What cannot go out now is sent once the session
    /// is active and the Watch app installed (sessionWatchStateDidChange).
    private func deliver() {
        let session = WCSession.default
        guard !pending.isEmpty, session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        // A context replaces the one before it, so the other half goes along again.
        let context = session.applicationContext.merging(pending) { _, new in new }
        if (try? session.updateApplicationContext(context)) != nil { pending = [:] }
    }

    /// The Watch sends high-stress alerts itself. False again once the Watch
    /// app is gone, so that nobody is left without any.
    var watchSendsHighStress: Bool {
        guard WCSession.isSupported(), UserDefaults.standard.bool(forKey: SyncKey.watchSendsHighStress) else { return false }
        let session = WCSession.default
        return session.activationState != .activated || (session.isPaired && session.isWatchAppInstalled)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        storeAlertSetting(applicationContext)
    }

    private func storeAlertSetting(_ context: [String: Any]) {
        guard let enabled = context[SyncKey.watchSendsHighStress] as? Bool else { return }
        UserDefaults.standard.set(enabled, forKey: SyncKey.watchSendsHighStress)
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.deliver() }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        // Pick up a setting that arrived while the app was not running.
        if state == .activated { storeAlertSetting(session.receivedApplicationContext) }
        DispatchQueue.main.async { self.deliver() }
    }

    /// A diagnostics log sent from the Watch's hidden developer screen. The
    /// file is deleted when this returns, so it is copied right away.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard file.metadata?["kind"] as? String == DiagnosticsTransfer.kind else { return }
        let destination = DiagnosticsData.watchLogURL
        try? FileManager.default.removeItem(at: destination)
        try? FileManager.default.copyItem(at: file.fileURL, to: destination)
    }

    /// A mood check-in or breathing session logged on the Watch.
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        WellbeingLog.receive(userInfo)
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // Happens when the user switches to another Apple Watch.
        session.activate()
    }
}
