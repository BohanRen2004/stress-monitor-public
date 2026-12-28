import StressCore
import SwiftUI

/// Settings: notifications on or off, and which kinds.
struct NotificationSettings: View {
    let theme: Theme
    @State private var notifier = PhoneNotifier.shared
    @State private var isSwitching = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: Binding(
                get: { notifier.isEnabled },
                set: { enabled in
                    isSwitching = true
                    Task {
                        await notifier.setEnabled(enabled)
                        isSwitching = false
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Notifications")).font(.body.weight(.bold)).foregroundStyle(theme.ink)
                    Text(tr("I tell you when you get tense, and stay quiet while you sleep."))
                        .font(.subheadline)
                        .foregroundStyle(theme.sub)
                }
            }
            .disabled(isSwitching)
            .padding(.vertical, 15)

            if notifier.isBlocked {
                Text(tr("Notifications are turned off for Phewy. Allow them in the iOS Settings app."))
                    .font(.subheadline)
                    .foregroundStyle(theme.sub)
                TextLink(title: tr("Open Settings"), theme: theme) {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
                .padding(.bottom, 8)
            } else if notifier.isEnabled {
                ForEach(PhoneNotifier.Kind.allCases) { KindToggle(kind: $0, theme: theme) }
                Text(tr("They can come a few minutes late. While you stay tense I remind you about every 30 minutes, at most 3 times in a row."))
                    .font(.subheadline)
                    .foregroundStyle(theme.sub)
                    .padding(.top, 6)
                    .padding(.bottom, 15)
            }
        }
        .tint(StressLevel.low.solid)
        .task { await notifier.refreshAuthorization() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await notifier.refreshAuthorization() }
        }
    }
}

private struct KindToggle: View {
    let kind: PhoneNotifier.Kind
    let theme: Theme
    @AppStorage private var isOn: Bool

    init(kind: PhoneNotifier.Kind, theme: Theme) {
        self.kind = kind
        self.theme = theme
        _isOn = AppStorage(wrappedValue: true, kind.storageKey)
    }

    var body: some View {
        Toggle(isOn: $isOn) { Text(kind.title).font(.body).foregroundStyle(theme.ink) }
            .padding(.leading, 16)
            .frame(minHeight: 48)
    }
}
