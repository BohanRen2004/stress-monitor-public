import Foundation
import StressCore
import WatchConnectivity

/// Sends the iPhone's 30-day baseline to the Watch app, whose own Health
/// store only keeps recent data. Uses the application context, so only the
/// latest baseline is delivered and it arrives even if the Watch app is closed.
final class WatchSync: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchSync()

    /// Not yet delivered: the session was still activating or the Watch app
    /// was not installed. Only touched on the main queue.
    private var pending: BaselineTransfer?

    override private init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ transfer: BaselineTransfer) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else {
            pending = transfer
            return
        }
        guard session.isPaired, session.isWatchAppInstalled else {
            // Sent as soon as the Watch app is installed (sessionWatchStateDidChange).
            pending = transfer
            return
        }
        guard let data = try? JSONEncoder().encode(transfer) else { return }
        do {
            try session.updateApplicationContext([SyncKey.baselineTransfer: data])
            pending = nil
        } catch {
            pending = transfer
        }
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
        DispatchQueue.main.async {
            guard let pending = self.pending else { return }
            self.send(pending)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        // Pick up a setting that arrived while the app was not running.
        if state == .activated { storeAlertSetting(session.receivedApplicationContext) }
        DispatchQueue.main.async {
            guard state == .activated, let pending = self.pending else { return }
            self.pending = nil
            self.send(pending)
        }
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
