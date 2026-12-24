import SwiftUI

@main
struct StressMonitorApp: App {
    @State private var model = StressViewModel()
    @State private var heart = HeartViewModel()
    @State private var today = TodayViewModel()
    @State private var trends = TrendsViewModel()
    @State private var tab = DemoLaunch.tab ?? "today"
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppLanguage.storageKey) private var language = AppLanguage.system.rawValue

    /// The introduction comes before the tabs, because opening a tab asks for
    /// Health access straight away.
    private enum Gate { case checking, welcome, app }
    @State private var gate: Gate = {
        if DemoLaunch.welcomePage != nil { return .welcome }
        // Screenshot and Simulator test runs go straight to the app.
        return DemoLaunch.isEnabled || DemoLaunch.seedsHealth || DemoLaunch.opensDiagnostics ? .app : .checking
    }()

    init() {
        WatchSync.shared.activate()
        // Hidden diagnostics mode: set up its HealthKit observers at launch so
        // background delivery can be measured.
        DiagnosticsRecorder.shared.startIfRecording()
        // Notifications: HealthKit only wakes the app for new readings when
        // an observer query is set up at launch.
        PhoneNotifier.shared.startIfEnabled()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch gate {
                case .checking:
                    Palette.background.ignoresSafeArea()
                        .task {
                            // Someone who already answered the Health sheet
                            // (an update from an older version) skips the introduction.
                            gate = await HealthKitService.shared.needsAuthorizationRequest() ? .welcome : .app
                        }
                case .welcome:
                    WelcomeView(startPage: (DemoLaunch.welcomePage ?? 1) - 1) { gate = .app }
                case .app:
                    tabs
                }
            }
            // Rebuild every screen when the language changes; the view models
            // (and the data they loaded) stay.
            .id(language)
            .environment(\.locale, AppLanguage(rawValue: language)?.locale ?? .autoupdatingCurrent)
            .tint(Palette.accent)
            .environment(model)
            .environment(heart)
            .environment(today)
            .environment(trends)
            #if DEBUG
            // Simulator test: shows the seeding progress for the UI test to read.
            .overlay(alignment: .bottom) {
                if DemoLaunch.seedsHealth { HealthSeedBanner() }
            }
            #endif
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task {
                    await model.refreshIfStale()
                    await today.refreshIfStale()
                    await trends.refreshIfStale()
                    await PhoneNotifier.shared.evaluate()
                }
            }
            .onChange(of: model.baseline) { _, baseline in
                // The Heart tab may have loaded, or still be loading, before the
                // baseline existed. A load in progress picks up the stored one.
                heart.baseline = baseline
                guard heart.phase == .loaded else { return }
                Task { try? await heart.matchStress(baseline: baseline) }
            }
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            TodayView(openStress: { tab = "stress" })
                .tabItem { Label(tr("Today"), systemImage: "gauge.with.dots.needle.67percent") }
                .tag("today")
            HomeView()
                .tabItem { Label(tr("Stress"), systemImage: "waveform.path.ecg") }
                .tag("stress")
            TrendsView()
                .tabItem { Label(tr("Trends"), systemImage: "chart.bar.xaxis") }
                .tag("trends")
            HeartView()
                .tabItem { Label(tr("Heart"), systemImage: "heart.text.square") }
                .tag("heart")
            SettingsView()
                .tabItem { Label(tr("Settings"), systemImage: "gearshape") }
                .tag("settings")
        }
        .task {
            // Load the stress score at launch whichever tab is open: this is
            // also what sends the 30-day baseline to the Watch.
            guard !DemoLaunch.isEnabled, !DemoLaunch.seedsHealth else { return }
            await model.load()
        }
    }
}
