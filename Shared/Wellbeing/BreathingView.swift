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
struct BreathingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Stage: Equatable {
        case ready
        case running(minutes: Int)
        case done(seconds: TimeInterval)
    }

    @State private var stage: Stage = .ready
    @State private var isInhaling = true
    /// Full size before the start, so the character greets at its best.
    @State private var scale: CGFloat = 0.8
    @State private var started = Date.now

    private let inhale: Double = 4
    private let exhale: Double = 6

    private var isRunning: Bool {
        if case .running = stage { return true }
        return false
    }

    private var minutes: Int {
        if case .running(let minutes) = stage { return minutes }
        return 0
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
            Headline(title: title, size: 44, theme: theme)
            subtitle.font(.body).foregroundStyle(theme.sub).multilineTextAlignment(.center).padding(.top, 8)
            Spacer(minLength: 0)
            character.frame(maxWidth: 340, maxHeight: 340)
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
            Text(title)
                .font(.system(size: 24, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            subtitle.font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    #endif

    private var character: some View {
        Buddy(mood: .calm)
            .scaleEffect(reduceMotion ? 0.8 : scale, anchor: UnitPoint(x: 0.5, y: 0.9))
    }

    private var title: String {
        switch stage {
        case .ready: tr("Breathe with me")
        case .running: isInhaling ? tr("Breathe in") : tr("Breathe out")
        case .done: tr("Well done")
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
        case .running(let minutes):
            TimelineView(.periodic(from: started, by: 1)) { context in
                let left = Double(minutes) * 60 - context.date.timeIntervalSince(started)
                Text(tr("%@ seconds left", "\(max(0, Int(left.rounded())))")).monospacedDigit()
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
        isInhaling = true
        stage = .running(minutes: minutes)
    }

    private func run() async {
        guard isRunning else {
            withAnimation(.easeInOut(duration: 0.6)) { scale = 0.8 }
            return
        }
        withAnimation(.easeOut(duration: 0.3)) { scale = 0.62 }
        try? await Task.sleep(for: .milliseconds(300))
        let end = started.addingTimeInterval(Double(minutes) * 60)
        while Date.now < end, !Task.isCancelled {
            Haptics.inhale()
            withAnimation(.easeInOut(duration: 0.4)) { isInhaling = true }
            withAnimation(.easeInOut(duration: inhale)) { scale = 1 }
            try? await Task.sleep(for: .seconds(inhale))
            guard !Task.isCancelled else { return }
            Haptics.exhale()
            withAnimation(.easeInOut(duration: 0.4)) { isInhaling = false }
            withAnimation(.easeInOut(duration: exhale)) { scale = 0.62 }
            try? await Task.sleep(for: .seconds(exhale))
        }
        guard !Task.isCancelled else { return }
        Haptics.success()
        finish()
    }

    private func finish() {
        guard isRunning else { return }
        let seconds = min(Date.now.timeIntervalSince(started), Double(minutes) * 60)
        WellbeingLog.shared.logBreathing(seconds: seconds)
        stage = .done(seconds: seconds)
    }

    private func log() {
        guard isRunning else { return }
        finish()
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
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
