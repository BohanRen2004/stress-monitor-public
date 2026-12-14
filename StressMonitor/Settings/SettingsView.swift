import SwiftUI

struct SettingsView: View {
    @AppStorage(AppLanguage.storageKey) private var language = AppLanguage.system.rawValue
    @AppStorage(DiagnosticsRecorder.unlockedKey) private var diagnosticsUnlocked = false
    @State private var versionTaps = 0
    /// Screenshot runs open diagnostics directly (`-demo YES -diagnostics YES`).
    @State private var showsDiagnostics = DemoLaunch.opensDiagnostics

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(tr("Language"), selection: Binding(
                        get: { AppLanguage(rawValue: language) ?? .system },
                        set: { newValue in
                            newValue.apply()
                            language = newValue.rawValue
                        }
                    )) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text(tr("Language"))
                } footer: {
                    Text(tr("The Apple Watch app follows the language of your Apple Watch."))
                }

                NotificationSettingsSection()

                Section {
                    Text(tr("All health data is read and processed on your devices. StressMonitor has no account and no server."))
                    Text(tr("Scores are estimates for your own tracking, not medical measurements, and are not meant to diagnose or treat any condition."))
                } header: {
                    Text(tr("About"))
                }
                .font(.footnote)
                .foregroundStyle(.secondary)

                if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                    LabeledContent(tr("Version"), value: version)
                        .contentShape(Rectangle())
                        // Seven taps unlock the hidden developer diagnostics.
                        .onTapGesture {
                            versionTaps += 1
                            if versionTaps >= 7 { diagnosticsUnlocked = true }
                        }
                }

                if diagnosticsUnlocked || DemoLaunch.opensDiagnostics {
                    Section {
                        NavigationLink(tr("Developer diagnostics")) { DiagnosticsView() }
                    } footer: {
                        Text(tr("Engineering tool for checking what Apple Watch writes to Health on a real device."))
                    }
                }
            }
            .navigationTitle(tr("Settings"))
            .navigationDestination(isPresented: $showsDiagnostics) { DiagnosticsView() }
        }
    }
}
