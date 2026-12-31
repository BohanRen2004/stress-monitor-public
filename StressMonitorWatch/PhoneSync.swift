import Foundation
import StressCore
import WatchConnectivity

/// Receives the 30-day baseline and the recovery history the iPhone app computes.
final class PhoneSync: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = PhoneSync()

    override private init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        // Pick up a context that arrived while the app was not running.
        if state == .activated {
            store(session.receivedApplicationContext)
            Task { @MainActor in self.sendAlertSetting(StressAlerts.shared.isEnabled) }
        }
    }

    /// Tells the iPhone whether the Watch sends high-stress alerts, so the
    /// iPhone does not send the same ones. Delivered even if its app is closed.
    func sendAlertSetting(_ enabled: Bool) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        try? WCSession.default.updateApplicationContext([SyncKey.watchSendsHighStress: enabled])
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        store(applicationContext)
    }

    /// A mood check-in or breathing session logged on the iPhone.
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        WellbeingLog.receive(userInfo)
    }

    /// Shown on the Watch diagnostics screen: when the last log transfer finished, or why it failed.
    static let lastSendKey = "diagnosticsLastSendResult"

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        guard fileTransfer.file.metadata?["kind"] as? String == DiagnosticsTransfer.kind else { return }
        let text = error.map { tr("Send failed: %@", DiagnosticsRecorder.describe($0)) }
            ?? tr("Sent %@", Date.now.formatted(date: .omitted, time: .standard))
        UserDefaults.standard.set(text, forKey: Self.lastSendKey)
    }

    private func store(_ context: [String: Any]) {
        let hasHistory = storeHistory(context)
        let hasBaseline = storeBaseline(context)
        guard hasHistory || hasBaseline else { return }
        Task { @MainActor in
            await WatchModel.shared.refresh(interactive: false, force: true)
        }
    }

    /// True when it is newer than the one stored.
    private func storeHistory(_ context: [String: Any]) -> Bool {
        guard let data = context[SyncKey.recoveryHistory] as? Data,
              let history = try? JSONDecoder().decode(RecoveryHistory.self, from: data),
              history.isUsable(at: .now) else { return false }
        if let existing = SharedStore.recoveryHistory, existing.computedAt >= history.computedAt { return false }
        SharedStore.recoveryHistory = history
        return true
    }

    private func storeBaseline(_ context: [String: Any]) -> Bool {
        // A baseline from another version of the iPhone app is on a different
        // scale. Keep what is stored rather than replace it with one that
        // would never be used.
        guard let data = context[SyncKey.baselineTransfer] as? Data,
              let transfer = try? JSONDecoder().decode(BaselineTransfer.self, from: data),
              transfer.baseline.isUsable, transfer.isCurrentAlgorithm else { return false }
        if let existing = SharedStore.baselineTransfer, existing.computedAt >= transfer.computedAt { return false }
        SharedStore.baselineTransfer = transfer
        return true
    }
}
