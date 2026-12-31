import SwiftUI

@main
struct StressMonitorApp: App {
    @State private var model = StressViewModel()
    @State private var heart = HeartViewModel()
    @State private var today = TodayViewModel()
    @State private var trends = TrendsViewModel()
    @State private var router = AppRouter()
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
        // Notifications and widgets: HealthKit only wakes the app for new
        // readings when an observer query is set up at launch.
        PhoneNotifier.shared.startObserving()
        // A language chosen before the widgets existed.
        AppLanguage.current.shareWithWidgets()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch gate {
                case .checking:
                    Theme.unsure.background.ignoresSafeArea()
                        .task {
                            // Someone who already answered the Health sheet
                            // (an update from an older version) skips the introduction.
                            gate = await HealthKitService.shared.needsAuthorizationRequest() ? .welcome : .app
                        }
                case .welcome:
                    WelcomeView(startPage: (DemoLaunch.welcomePage ?? 1) - 1) { gate = .app }
                case .app:
                    if DemoLaunch.tab == "settings" {
                        // The Simulator test needs the settings on their own.
                        SettingsView().task { await loadAtLaunch() }
                    } else {
                        tabs
                    }
                }
            }
            // Rebuild every screen when the language changes; the view models
            // (and the data they loaded) stay.
            .id(language)
            .environment(\.locale, AppLanguage(rawValue: language)?.locale ?? .autoupdatingCurrent)
            .tint(Theme.plain.ink)
            .environment(model)
            .environment(heart)
            .environment(today)
            .environment(trends)
            .environment(router)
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
        NavigationStack(path: $router.path) {
            Group {
                switch router.tab {
                case .today: TodayView()
                case .trends: TrendsView()
                case .body: BodyView()
                }
            }
            .navigationDestination(for: Screen.self) { screen in
                switch screen {
                case .why: WhyView()
                case .day: DayView()
                case .feel: FeelView()
                case .feelings: FeelingsView()
                case .breathe: BreathingView()
                case .measure: MeasureView()
                case .talk: TalkView()
                case .week: WeekView()
                case .month: MonthView()
                case .months: MonthsView()
                case .impact: ImpactView()
                case .plan: PlanView()
                case .recovery: RecoveryView()
                case .hrv: HRVView()
                case .sleep: SleepView()
                case .activity: ActivityView()
                case .heart: HeartView()
                case .bodyAge: BodyAgeView()
                case .journal: JournalView()
                }
            }
        }
        // The Sleep page is dark in light mode too; the back button follows it.
        .tint(router.path.last == .sleep ? Theme.night.ink : Theme.plain.ink)
        .sheet(isPresented: $router.showsSettings) { SettingsView().tint(Theme.plain.ink) }
        // A tap on a widget always lands on how you are now.
        .onOpenURL { url in
            guard url == HomeWidgetView.todayURL else { return }
            router.showsSettings = false
            router.tab = .today
            router.path = []
        }
        .task { await loadAtLaunch() }
        .task { await keepFresh() }
    }

    /// The watch measures every few minutes. While the app is open and in
    /// front, look again every few minutes, so "measured 30 minutes ago" does
    /// not sit there until someone pulls down.
    @MainActor
    private func keepFresh() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { continue }
            await model.refreshIfStale(olderThan: 4 * 60)
            await today.refreshIfStale()
        }
    }

    /// Loads the stress score at launch whichever tab is open: this is also
    /// what sends the 30-day baseline to the Watch.
    private func loadAtLaunch() async {
        #if DEBUG
        if DemoLaunch.isEnabled { return loadDemo() }
        #endif
        guard !DemoLaunch.seedsHealth else { return }
        await model.load()
        // Today's plan is on the first screen, and the Watch waits for the history.
        await today.load()
    }

    #if DEBUG
    private func loadDemo() {
        model.loadDemo()
        today.loadDemo()
        trends.loadDemo()
        heart.loadDemo(baseline: model.baseline)
    }
    #endif
}
