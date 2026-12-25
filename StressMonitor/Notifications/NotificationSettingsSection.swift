import SwiftUI

/// Settings: notifications on or off, and which kinds.
struct NotificationSettingsSection: View {
    @State private var notifier = PhoneNotifier.shared
    @State private var isSwitching = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Section {
            Toggle(tr("Notifications"), isOn: Binding(
                get: { notifier.isEnabled },
                set: { enabled in
                    isSwitching = true
                    Task {
                        await notifier.setEnabled(enabled)
                        isSwitching = false
                    }
                }
            ))
            .disabled(isSwitching)

            if notifier.isEnabled {
                ForEach(PhoneNotifier.Kind.allCases) { kind in
                    KindToggle(kind: kind)
                }
            }
        } header: {
            Text(tr("Notifications"))
        } footer: {
            if notifier.isBlocked {
                Text(tr("Notifications are turned off for Phewy. Allow them in the iOS Settings app."))
            } else {
                Text(tr("Your iPhone checks for new Apple Watch readings in the background, so notifications can arrive late. Nothing about readings is sent while you are usually asleep, and at most one reading per hour. While you stay tense, a reminder comes about every 30 minutes, at most 3 in a row."))
            }
        }
        .task { await notifier.refreshAuthorization() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await notifier.refreshAuthorization() }
        }
    }
}

private struct KindToggle: View {
    let kind: PhoneNotifier.Kind
    @AppStorage private var isOn: Bool

    init(kind: PhoneNotifier.Kind) {
        self.kind = kind
        _isOn = AppStorage(wrappedValue: true, kind.storageKey)
    }

    var body: some View {
        Toggle(kind.title, isOn: $isOn)
    }
}
