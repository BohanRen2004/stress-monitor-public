import StressCore
import SwiftUI

/// Where the Watch app is: which page, what is pushed and what is shown on top.
@MainActor
@Observable
final class WatchRouter {
    enum Page: String, Hashable { case now, recovery, today }
    enum Route: Hashable { case detail, hrv, plan }
    enum Sheet: String, Identifiable {
        case breathe, mood, measure
        var id: String { rawValue }
    }

    /// Screenshot runs open another page with `-page recovery` or `-page today`. Set before the
    /// first frame: a vertical page view ignores a selection changed in `.task`.
    var page: Page = DemoLaunch.isEnabled ? DemoLaunch.watchPage.flatMap(Page.init(rawValue:)) ?? .now : .now
    var path: [Route] = []
    var sheet: Sheet?
    /// Hidden developer diagnostics: long-press "Checked Health" for 2 s.
    var showsDiagnostics = DemoLaunch.opensDiagnostics
}

/// Three vertical pages, turned with the Digital Crown: "Now" is the character
/// and one line, then recovery with how hard to go today, and "Today" is a plain list (HRV, today's stress, how you feel,
/// breathing, sleep, steps, daylight).
struct WatchHomeView: View {
    @Environment(WatchModel.self) private var model
    @State private var router = WatchRouter()

    var body: some View {
        NavigationStack(path: $router.path) {
            // Redraw once a minute so "x min ago" and the stale warning stay true.
            TimelineView(.everyMinute) { context in
                let now = model.demoClock ?? context.date
                TabView(selection: $router.page) {
                    NowPage(now: now).tag(WatchRouter.Page.now)
                    RecoveryPage().tag(WatchRouter.Page.recovery)
                    TodayPage(now: now).tag(WatchRouter.Page.today)
                }
                .tabViewStyle(.verticalPage)
            }
            .navigationDestination(for: WatchRouter.Route.self) { route in
                switch route {
                case .detail: StressDetailView()
                case .hrv: HRVPage()
                case .plan: PlanDetailView()
                }
            }
        }
        .sheet(item: $router.sheet) { sheet in
            NavigationStack {
                switch sheet {
                case .breathe: BreathingView()
                case .mood: MoodPicker()
                case .measure: MeasureNowView()
                }
            }
            // Without it the page underneath shines through in colour.
            .presentationBackground(.black)
        }
        .sheet(isPresented: $router.showsDiagnostics) {
            NavigationStack { WatchDiagnosticsView() }
        }
        .environment(router)
        .task {
            #if DEBUG
            if DemoLaunch.isEnabled {
                model.loadDemo()
                openDemoScreen()
                return
            }
            #endif
            await model.refresh()
        }
    }

    #if DEBUG
    /// Screenshot runs open a screen with `-sheet breathe`.
    private func openDemoScreen() {
        switch DemoLaunch.sheet {
        case "detail": router.path = [.detail]
        case "hrv": router.path = [.hrv]
        case "plan": router.path = [.plan]
        case "breathe": router.sheet = .breathe
        case "mood": router.sheet = .mood
        case "measure": router.sheet = .measure
        default: break
        }
    }
    #endif
}

// MARK: - Now

/// One glance: the character, how you are in words, and one line under it.
/// Tapping it starts a minute of breathing when you are tense, measures when
/// the last reading is old, and opens today's detail otherwise.
private struct NowPage: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchRouter.self) private var router
    let now: Date

    private var allAsleep: Bool { (model.analysis?.todayAsleepReadings ?? 0) > 0 }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .containerBackground(.black, for: .tabView)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle, .loading:
            page(.unsure, title: tr("One moment…"), detail: "")
        case .ready:
            if let score = model.analysis?.current { ready(score) }
        case .noReadingToday:
            page(allAsleep ? .sleepy : .unsure, title: tr("I haven’t seen you today"),
                 detail: allAsleep ? tr("I’ve only seen you asleep so far. Sit still for a few minutes.") : tr("Sit still for a few minutes"))
        case .noData:
            page(.unsure, title: tr("I can’t see your data yet"), detail: tr("Allow access in the Health app on your iPhone"))
        case .collecting(let days, let needed):
            page(.unsure, title: tr("I’m getting to know you"), detail: tr("Day %@ of %@", "\(days)", "\(needed)"))
        case .unavailable:
            page(.unsure, title: tr("I can’t see your data yet"), detail: tr("This device has no health data."))
        case .failed(let message):
            page(.unsure, title: tr("I couldn’t read your health data"), detail: message)
        }
    }

    @ViewBuilder
    private func ready(_ score: StressScore) -> some View {
        let isFresh = model.freshness(at: now) == .fresh
        let needsBreak = isFresh && score.level != .low
        Button {
            if !isFresh {
                router.sheet = .measure
            } else if needsBreak {
                router.sheet = .breathe
            } else {
                router.path.append(.detail)
            }
        } label: {
            if isFresh {
                page(BuddyMood(score.level), title: score.level.headline,
                     detail: needsBreak ? tr("Tap me to breathe for 1 minute") : tr("Measured %@", timeAgo(score.date, now: now)))
            } else {
                page(.unsure, title: tr("I’m not sure how you are now"), detail: tr("Last reading: %@", timeAgo(score.date, now: now)) + "\n" + tr("Tap me to measure now"))
            }
        }
        .buttonStyle(.plain)
    }

    private func page(_ mood: BuddyMood, title: String, detail: String) -> some View {
        VStack(spacing: 4) {
            Buddy(mood: mood, isLively: true).frame(maxWidth: 130, maxHeight: 130)
            Text(title)
                .font(.system(size: 26, weight: .heavy))
                .lineLimit(2)
                .minimumScaleFactor(0.55)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
    }
}

// MARK: - Shared pieces

struct UpdatedLine: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchRouter.self) private var router
    let now: Date

    var body: some View {
        if let lastRefreshed = model.lastRefreshed {
            Text(tr("Checked Health %@", timeAgo(lastRefreshed, now: now)))
                .font(.caption2)
                .foregroundStyle(.secondary)
                // Hidden developer diagnostics for real-device validation.
                .onLongPressGesture(minimumDuration: 2) { router.showsDiagnostics = true }
        }
    }
}
