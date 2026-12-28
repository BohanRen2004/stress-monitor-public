import StressCore
import SwiftUI
import WidgetKit

/// Everything that can be changed or read up on, in the same plain rows as
/// the other screens.
struct SettingsView: View {
    /// Screens that open on top of the settings.
    private enum Page: Hashable { case widget, diagnostics }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented
    @Environment(\.openURL) private var openURL
    #if DEBUG
    @Environment(StressViewModel.self) private var stress
    @Environment(HeartViewModel.self) private var heart
    @Environment(TodayViewModel.self) private var today
    @Environment(TrendsViewModel.self) private var trends
    #endif
    @AppStorage(AppLanguage.storageKey) private var language = AppLanguage.system.rawValue
    @AppStorage(DiagnosticsRecorder.unlockedKey) private var diagnosticsUnlocked = false
    @State private var versionTaps = 0
    @State private var showsWelcome = false
    /// Screenshot runs open a page directly (`-demo YES -diagnostics YES`,
    /// `-tab settings -screen widget`).
    @State private var path: [Page] = DemoLaunch.opensDiagnostics ? [.diagnostics]
        : DemoLaunch.isEnabled && DemoLaunch.screen == "widget" ? [.widget] : []

    private let theme = Theme.calm

    var body: some View {
        NavigationStack(path: $path) {
            DetailPage(theme: theme) {
                VStack(spacing: 0) {
                    Buddy(mood: .calm, isLively: true).frame(width: 110, height: 110)
                    Headline(title: tr("Settings"), theme: theme).padding(.bottom, 16)
                    NotificationSettings(theme: theme)
                    RowLine(theme: theme)
                    languages
                    RowLine(theme: theme)
                    LinkRow(title: tr("Put me on your Home Screen"), theme: theme) { path.append(.widget) }
                    RowLine(theme: theme)
                    LinkRow(title: tr("See the introduction again"), theme: theme) { showsWelcome = true }
                    RowLine(theme: theme)
                    WebRow(title: tr("How I work out your stress"), theme: theme) { openURL(AppLinks.howItWorks) }
                    RowLine(theme: theme)
                    WebRow(title: tr("Help and feedback"), theme: theme) { openURL(AppLinks.support) }
                    RowLine(theme: theme)
                    WebRow(title: tr("Privacy policy"), theme: theme) { openURL(AppLinks.privacy) }
                    RowLine(theme: theme)
                    extras
                    version
                    SmallPrint(text: tr("Your health data stays on your devices. No account, nothing is uploaded."), theme: theme)
                        .padding(.top, 14)
                    SmallPrint(text: tr("My scores are estimates, not medical measurements. Ask a doctor before you decide anything about your health."), theme: theme)
                        .padding(.top, 10)
                }
            }
            .toolbar {
                if isPresented {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("Done")) { dismiss() }.fontWeight(.bold)
                    }
                }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .widget: WidgetGuide { path.removeAll() }
                case .diagnostics: DiagnosticsView()
                }
            }
        }
        .fullScreenCover(isPresented: $showsWelcome) { WelcomeView { showsWelcome = false } }
    }

    private var languages: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Language")).font(.body.weight(.bold)).foregroundStyle(theme.ink)
            Picker(tr("Language"), selection: Binding(
                get: { AppLanguage(rawValue: language) ?? .system },
                set: { newValue in
                    newValue.apply()
                    language = newValue.rawValue
                    WidgetCenter.shared.reloadAllTimelines()
                }
            )) {
                ForEach(AppLanguage.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            Text(tr("The Apple Watch app follows the language of your Apple Watch."))
                .font(.subheadline)
                .foregroundStyle(theme.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 15)
    }

    private var version: some View {
        FactRow(title: tr("Version"), value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "", theme: theme)
            .contentShape(Rectangle())
            // Seven taps unlock the hidden developer diagnostics.
            .onTapGesture {
                versionTaps += 1
                if versionTaps >= 7 { diagnosticsUnlocked = true }
            }
    }

    @ViewBuilder
    private var extras: some View {
        #if DEBUG
        if !DemoLaunch.isEnabled {
            LinkRow(title: tr("Demo data"), theme: theme) {
                stress.loadDemo()
                today.loadDemo()
                trends.loadDemo()
                heart.loadDemo(baseline: stress.baseline)
                dismiss()
            }
            RowLine(theme: theme)
        }
        #endif
        if diagnosticsUnlocked {
            LinkRow(title: tr("Developer diagnostics"), theme: theme) { path.append(.diagnostics) }
            RowLine(theme: theme)
        }
    }
}

/// A row that leaves the app for a web page.
private struct WebRow: View {
    let title: String
    let theme: Theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title).font(.body.weight(.bold)).foregroundStyle(theme.ink)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(theme.ink.opacity(0.6))
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 6)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityAddTraits(.isLink)
    }
}

/// How to get the widget onto the Home Screen, with the widget as it will look.
private struct WidgetGuide: View {
    let onDone: () -> Void

    private var appName: String {
        Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] as? String ?? tr("Phewy")
    }

    var body: some View {
        let theme = Theme.plain
        // Someone without a reading yet still sees what they would get.
        let shown = (DemoLaunch.isEnabled ? nil : SharedStore.snapshot?.fresh(at: .now)) ?? .example
        DetailPage(theme: theme) {
            VStack(spacing: 0) {
                Headline(title: tr("Put me on your Home Screen"), detail: tr("One look, without opening the app"), theme: theme)
                    .padding(.bottom, 22)
                sample(shown, size: .medium).frame(maxWidth: 338, minHeight: 158, maxHeight: 158)
                sample(shown, size: .small).frame(width: 158, height: 158).padding(.top, 16)
                StepList(steps: [
                    tr("On the Home Screen, touch and hold an empty spot until the apps jiggle"),
                    tr("Tap Edit at the top left, then Add Widget"),
                    tr("Search for %@, pick a size and add it", appName),
                ], theme: theme)
                .padding(.vertical, 26)
                SmallPrint(text: tr("I also fit on the Lock Screen: touch and hold it, tap Customize, then add a widget."), theme: theme)
                    .padding(.bottom, 24)
                MainButton(title: tr("Got it"), theme: theme, action: onDone)
            }
        }
    }

    private func sample(_ snapshot: StressSnapshot, size: HomeWidgetView.Size) -> some View {
        let view = HomeWidgetView(snapshot: snapshot, now: snapshot.date, size: size)
        return view
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(view.theme.background, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .accessibilityElement(children: .combine)
    }
}
