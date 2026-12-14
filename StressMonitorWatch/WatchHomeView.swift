import StressCore
import SwiftUI

/// Where the Watch app is: which page, what is pushed and what is shown on top.
@MainActor
@Observable
final class WatchRouter {
    enum Page: Hashable { case now, today }
    enum Route: Hashable { case detail }
    enum Sheet: String, Identifiable {
        case breathe, mood
        var id: String { rawValue }
    }

    /// Screenshot runs open the Today page with `-page today`. Set before the
    /// first frame: a vertical page view ignores a selection changed in `.task`.
    var page: Page = DemoLaunch.isEnabled && DemoLaunch.watchPage == "today" ? .today : .now
    var path: [Route] = []
    var sheet: Sheet?
    /// Hidden developer diagnostics: long-press "Checked Health" for 2 s.
    var showsDiagnostics = DemoLaunch.opensDiagnostics
}

/// Two vertical pages, turned with the Digital Crown: "Now" answers "how am I
/// right now?" at a glance, "Today" holds the cards (HRV trend, sleep, mood,
/// breathing, daylight, steps).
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
                    TodayPage(now: now).tag(WatchRouter.Page.today)
                }
                .tabViewStyle(.verticalPage)
            }
            .navigationDestination(for: WatchRouter.Route.self) { route in
                switch route {
                case .detail: StressDetailView()
                }
            }
        }
        .sheet(item: $router.sheet) { sheet in
            NavigationStack {
                switch sheet {
                case .breathe: BreathingView()
                case .mood: MoodPicker()
                }
            }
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
        case "breathe": router.sheet = .breathe
        case "mood": router.sheet = .mood
        default: break
        }
    }
    #endif
}

// MARK: - Now

/// One glance: a glowing orb in the colour of the stress level, what it means
/// in words, the HRV behind it, where it sits on the scale and how old it is.
private struct NowPage: View {
    @Environment(WatchModel.self) private var model
    @Environment(WatchRouter.self) private var router
    let now: Date

    private var score: StressScore? { model.phase == .ready ? model.analysis?.current : nil }
    private var isStale: Bool { model.freshness(at: now) != .fresh }
    private var allAsleep: Bool { model.phase == .noReadingToday && (model.analysis?.todayAsleepReadings ?? 0) > 0 }

    /// The page is washed in the level's colour, grey once the reading is old.
    private var tint: Color {
        if let score { return isStale ? .gray : score.level.color }
        return allAsleep ? Palette.sleep : Palette.accent
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .containerBackground(
                LinearGradient(colors: [tint.opacity(0.5), tint.opacity(0.12), .black], startPoint: .top, endPoint: .bottom),
                for: .tabView
            )
            .navigationTitle(tr("Stress"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { RefreshButton() }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button(tr("How do you feel?"), systemImage: "face.smiling") { router.sheet = .mood }
                    Spacer()
                    Button(tr("Breathe"), systemImage: "wind") { router.sheet = .breathe }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle, .loading:
            ProgressView()

        case .ready:
            if let score {
                ready(score)
            }

        case .noReadingToday:
            waiting(
                symbol: allAsleep ? "moon.zzz.fill" : "hourglass",
                title: allAsleep ? tr("Readings from sleep") : tr("No reading yet"),
                detail: allAsleep
                    ? tr("They count toward recovery. Stress appears once you are awake and still.")
                    : tr("Apple Watch measures HRV while you are still.")
            )

        case .collecting(let days, let needed):
            waiting(symbol: "chart.line.uptrend.xyaxis", title: tr("Learning your baseline"),
                    detail: tr("%@ of %@ days so far", "\(days)", "\(needed)"))

        case .unavailable:
            waiting(symbol: "heart.slash", title: tr("Health unavailable"),
                    detail: tr("Health data is not available on this device."))

        case .failed(let message):
            waiting(symbol: "exclamationmark.triangle", title: tr("Could not read Health"), detail: message)
        }
    }

    private func ready(_ score: StressScore) -> some View {
        // The scale sits on the left: the page dots use the right edge, by the crown.
        HStack(alignment: .center, spacing: 6) {
            LevelScale(value: score.value, dimmed: isStale)
                .frame(width: 8)
                .padding(.vertical, 14)

            VStack(spacing: 4) {
                StressOrb(tint: tint, dimmed: isStale) {
                    VStack(spacing: -4) {
                        Text("\(score.value)")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text(tr(score.level.title))
                            .font(.system(.caption2, design: .rounded).weight(.semibold))
                    }
                    .foregroundStyle(.black.opacity(0.78))
                }
                .frame(width: 84, height: 84)
                // The orb is the biggest target on the page; it opens the detail too.
                .onTapGesture { router.path.append(.detail) }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)

                Button {
                    router.path.append(.detail)
                } label: {
                    VStack(spacing: 0) {
                        Text(score.level.feeling)
                            .font(.system(.headline, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        HStack(spacing: 2) {
                            Text(tr("HRV %@ ms", "\(Int(score.hrvMs.rounded()))"))
                            Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)

                Label(
                    isStale
                        ? tr("Over 4 h old")
                        : tr("%@ · %@", score.date.formatted(.dateTime.hour().minute()), timeAgo(score.date, now: now)),
                    systemImage: isStale ? "clock.badge.exclamationmark" : "clock"
                )
                .font(.caption2)
                .foregroundStyle(isStale ? Palette.fair : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 4)
    }

    private func waiting(symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            StressOrb(tint: tint, dimmed: true) {
                Image(systemName: symbol)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.7))
            }
            .frame(width: 70, height: 70)
            Text(title).font(.system(.headline, design: .rounded))
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
            if model.latestHeartRate != nil {
                HeartRateRow(now: now).padding(.top, 2)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 6)
    }
}

/// A softly glowing ball in the level's colour. It breathes slowly while the
/// reading is fresh and the screen is fully on.
struct StressOrb<Center: View>: View {
    let tint: Color
    var dimmed = false
    @ViewBuilder var center: Center

    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var expanded = false

    var body: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(dimmed ? 0.15 : 0.4))
                .blur(radius: 10)
                .scaleEffect(expanded ? 1.14 : 1.0)
            Circle()
                .fill(tint.opacity(dimmed ? 0.55 : 1))
                .overlay(
                    // A highlight up and to the left gives the ball some depth.
                    Circle().fill(RadialGradient(
                        colors: [.white.opacity(0.55), .white.opacity(0)],
                        center: UnitPoint(x: 0.32, y: 0.28),
                        startRadius: 0,
                        endRadius: 46
                    ))
                )
                .scaleEffect(expanded ? 1.03 : 0.97)
            center
        }
        .onAppear(perform: startBreathing)
        .onChange(of: isLuminanceReduced) { startBreathing() }
        .onChange(of: dimmed) { startBreathing() }
    }

    private func startBreathing() {
        let animates = !dimmed && !isLuminanceReduced && !DemoLaunch.isEnabled
        if animates {
            withAnimation(.easeInOut(duration: 4).repeatForever(autoreverses: true)) { expanded = true }
        } else {
            withAnimation(.default) { expanded = false }
        }
    }
}

/// A vertical scale, green at the bottom to red at the top, with a knob at
/// the current score.
struct LevelScale: View {
    let value: Int
    var dimmed = false

    var body: some View {
        GeometryReader { proxy in
            let fraction = Double(min(max(value, 0), 100)) / 100
            let knob = proxy.size.width + 4
            ZStack(alignment: .top) {
                Capsule()
                    .fill(LinearGradient(gradient: .stress, startPoint: .bottom, endPoint: .top))
                    .saturation(dimmed ? 0 : 1)
                    .opacity(dimmed ? 0.5 : 1)
                Circle()
                    .fill(.white)
                    .overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: 2))
                    .frame(width: knob, height: knob)
                    .offset(y: (proxy.size.height - knob) * (1 - fraction))
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement()
        .accessibilityLabel(tr("Stress"))
        .accessibilityValue("\(value)")
    }
}

// MARK: - Shared pieces

struct HeartRateRow: View {
    @Environment(WatchModel.self) private var model
    let now: Date

    var body: some View {
        if let latest = model.latestHeartRate {
            HStack {
                Image(systemName: "heart.fill").foregroundStyle(Palette.heart)
                Text(tr("%@ bpm", "\(Int(latest.bpm.rounded()))")).font(.system(.headline, design: .rounded)).monospacedDigit()
                Spacer()
                Text(timeAgo(latest.date, now: now)).font(.caption2).foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(Palette.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

struct RefreshButton: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        Button {
            Task { await model.refresh(force: true) }
        } label: {
            if model.isRefreshing {
                ProgressView()
            } else {
                Image(systemName: "arrow.clockwise")
            }
        }
        .disabled(model.isRefreshing || model.isDemo)
        .accessibilityLabel(tr("Refresh"))
    }
}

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

/// "just now", "12 min ago", "3 h ago".
func timeAgo(_ date: Date, now: Date) -> String {
    let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
    if minutes < 1 { return tr("just now") }
    if minutes < 60 { return tr("%@ min ago", "\(minutes)") }
    return tr("%@ h ago", "\(minutes / 60)")
}
