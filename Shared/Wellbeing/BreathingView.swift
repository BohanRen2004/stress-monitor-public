import StressCore
import SwiftUI
#if os(watchOS)
import WatchKit
#else
import UIKit
#endif

/// A short paced-breathing session with the character: it grows for 4 seconds
/// (breathe in) and shrinks for 6 (breathe out), with a tap on the wrist at
/// each turn so it works with eyes closed. Slow breathing like this tends to
/// calm the body; it is a relaxation exercise, not a treatment.
///
/// Words and size come from the time since the start, inside a `TimelineView`.
/// When the wrist goes down, watchOS keeps showing the app but redraws nothing
/// else, so counting along would leave "Breathe out" on screen for good.
struct BreathingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Stage: Equatable {
        case ready
        case running(minutes: Int)
        case done(seconds: TimeInterval)
    }

    @State private var stage: Stage = .ready
    @State private var started = Date.now
    #if os(watchOS)
    /// Keeps the exercise and its taps going while the wrist is down.
    @State private var session: WKExtendedRuntimeSession?
    #endif

    private static let restingScale: CGFloat = 0.8

    private var isRunning: Bool {
        if case .running = stage { return true }
        return false
    }

    private var pace: BreathingPace {
        if case .running(let minutes) = stage { return BreathingPace(duration: Double(minutes) * 60) }
        return BreathingPace(duration: 0)
    }

    var body: some View {
        page
            .task(id: stage) { await run() }
            // Leaving in the middle still counts the time breathed.
            .onDisappear { log() }
            #if os(iOS)
            .onChange(of: isRunning) { _, running in UIApplication.shared.isIdleTimerDisabled = running }
            #endif
    }

    #if os(iOS)
    private var page: some View {
        let theme = Theme.calm
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            ticking { Headline(title: title(at: $0), size: 44, theme: theme) }
            subtitle.font(.body).foregroundStyle(theme.sub).multilineTextAlignment(.center).padding(.top, 8)
            // Right under the words; it needs no gap, being drawn smaller than
            // its frame except at the top of a breath.
            character.frame(maxWidth: 360, maxHeight: 360)
            Spacer(minLength: 0)
            MainButton(title: action, theme: theme, action: toggle)
            // Keeps its room while hidden, so nothing jumps at the start.
            TextLink(title: tr("Longer: 3 minutes"), theme: theme) { start(minutes: 3) }
                .opacity(isRunning ? 0 : 1)
                .disabled(isRunning)
                .padding(.top, 6)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .detailBar(theme)
    }
    #else
    private var page: some View {
        VStack(spacing: 4) {
            // The character is the button: the small screen has no room for both.
            Button(action: toggle) { character.frame(maxWidth: 130, maxHeight: 130) }
                .buttonStyle(.plain)
                .accessibilityLabel(action)
            ticking { Text(title(at: $0)) }
                .font(.system(size: 24, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            subtitle.font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    #endif

    private var character: some View {
        ticking { elapsed in
            Buddy(mood: .calm)
                .scaleEffect(scale(at: elapsed), anchor: UnitPoint(x: 0.5, y: 0.9))
        }
    }

    /// Redraws with the seconds since the start: smoothly while the screen is
    /// on, once a second while it is dimmed. Nil means not running, or redrawn
    /// too rarely to say which way to breathe.
    private func ticking<Content: View>(@ViewBuilder content: @escaping (TimeInterval?) -> Content) -> some View {
        TimelineView(BreathingSchedule(started: started, isRunning: isRunning)) { context in
            content(isRunning && context.cadence != .minutes ? max(0, context.date.timeIntervalSince(started)) : nil)
        }
    }

    private func scale(at elapsed: TimeInterval?) -> CGFloat {
        guard let elapsed, !reduceMotion else { return Self.restingScale }
        let breath = CGFloat(0.62 + 0.38 * pace.fullness(at: elapsed))
        // Eases from the resting size into the first breath.
        let blend = CGFloat(min(1, elapsed / 0.5))
        return Self.restingScale + (breath - Self.restingScale) * blend
    }

    private func title(at elapsed: TimeInterval?) -> String {
        switch stage {
        case .ready: return tr("Breathe with me")
        case .running:
            guard let elapsed else { return tr("Breathe with me") }
            return pace.phase(at: elapsed) == .inhale ? tr("Breathe in") : tr("Breathe out")
        case .done: return tr("Well done")
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        switch stage {
        case .ready:
            #if os(watchOS)
            Text(tr("Tap me to start"))
            #else
            Text(tr("In when I grow, out when I shrink"))
            #endif
        case .running:
            ticking { elapsed in
                // Invisible rather than gone, so nothing jumps.
                Text(tr("%@ seconds left", "\(Int(pace.secondsLeft(at: elapsed ?? 0).rounded(.up)))"))
                    .monospacedDigit()
                    .opacity(elapsed == nil ? 0 : 1)
            }
        case .done(let seconds):
            Text(seconds < 60
                 ? tr("You breathed slowly for %@ seconds", "\(Int(seconds.rounded()))")
                 : tr("You breathed slowly for %@ min", "\(Int((seconds / 60).rounded()))"))
        }
    }

    private var action: String {
        switch stage {
        case .ready: tr("Start")
        case .running: tr("End")
        case .done: tr("Once more")
        }
    }

    private func toggle() {
        if isRunning { finish() } else { start(minutes: 1) }
    }

    private func start(minutes: Int) {
        started = .now
        stage = .running(minutes: minutes)
        #if os(watchOS)
        // One session per exercise; it can only start while the app is active,
        // which it is right after a tap.
        session?.invalidate()
        session = WKExtendedRuntimeSession()
        session?.start()
        #endif
    }

    /// Taps at each turn, then ends the exercise. Every wait aims at a moment
    /// on the clock, so a late wake-up is never passed on to the next breath.
    private func run() async {
        guard isRunning else { return }
        let pace = pace
        var elapsed: TimeInterval = 0
        while let turn = pace.nextTurn(from: elapsed) {
            guard await wait(until: turn.time) else { return }
            // Woken much too late: this turn is over, go on with the next one.
            if Date.now.timeIntervalSince(started) - turn.time < 1 {
                if turn.phase == .inhale { Haptics.inhale() } else { Haptics.exhale() }
            }
            elapsed = max(turn.time + 0.01, Date.now.timeIntervalSince(started))
        }
        guard await wait(until: pace.duration) else { return }
        Haptics.success()
        finish()
    }

    /// False when the exercise was ended meanwhile.
    private func wait(until time: TimeInterval) async -> Bool {
        let seconds = time - Date.now.timeIntervalSince(started)
        if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
        return !Task.isCancelled
    }

    private func finish() {
        guard isRunning else { return }
        let seconds = min(max(0, Date.now.timeIntervalSince(started)), pace.duration)
        WellbeingLog.shared.logBreathing(seconds: seconds)
        withAnimation(.easeInOut(duration: 0.6)) { stage = .done(seconds: seconds) }
        #if os(watchOS)
        session?.invalidate()
        session = nil
        #endif
    }

    private func log() {
        guard isRunning else { return }
        finish()
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
    }
}

/// Thirty redraws a second while someone is looking, one a second while the
/// Watch is dimmed, and none that matter before and after the exercise.
private struct BreathingSchedule: TimelineSchedule {
    let started: Date
    let isRunning: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> PeriodicTimelineSchedule.Entries {
        let step: TimeInterval = !isRunning ? 3600 : mode == .lowFrequency ? 1 : 1.0 / 30
        return PeriodicTimelineSchedule(from: started, by: step).entries(from: startDate, mode: mode)
    }
}

/// A tap on the wrist (Watch) or a soft tick (iPhone) at each turn of the breath.
enum Haptics {
    @MainActor static func inhale() {
        #if os(watchOS)
        WKInterfaceDevice.current().play(.directionUp)
        #else
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        #endif
    }

    @MainActor static func exhale() {
        #if os(watchOS)
        WKInterfaceDevice.current().play(.directionDown)
        #else
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    @MainActor static func success() {
        #if os(watchOS)
        WKInterfaceDevice.current().play(.success)
        #else
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
}
