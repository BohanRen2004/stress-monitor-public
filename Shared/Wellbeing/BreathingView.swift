import SwiftUI
#if os(watchOS)
import WatchKit
#else
import UIKit
#endif

/// A short paced-breathing session: in for 4 seconds, out for 6, with a tap on
/// the wrist at each turn so it works with eyes closed. Slow breathing like
/// this tends to calm the body; it is a relaxation exercise, not a treatment.
struct BreathingView: View {
    @Environment(\.dismiss) private var dismiss

    private enum Stage: Equatable {
        case setup
        case running(minutes: Int)
        case done(seconds: TimeInterval)
    }

    @State private var stage: Stage = .setup

    #if os(watchOS)
    private let ballSize: CGFloat = 64
    #else
    private let ballSize: CGFloat = 140
    #endif

    var body: some View {
        Group {
            switch stage {
            case .setup:
                setup
            case .running(let minutes):
                BreathingSession(minutes: minutes) { seconds in
                    WellbeingLog.shared.logBreathing(seconds: seconds)
                    stage = .done(seconds: seconds)
                }
            case .done(let seconds):
                done(seconds: seconds)
            }
        }
        .navigationTitle(tr("Breathe"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(tr("Close")) { dismiss() }
            }
        }
        #endif
    }

    private var setup: some View {
        ScrollView {
            VStack(spacing: 10) {
                BreathingBall(expanded: false)
                    .frame(width: ballSize, height: ballSize)
                Text(tr("In for 4 s, out for 6 s."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Text(tr("Slow breathing can help you settle. It is a relaxation exercise, not a treatment."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                ForEach([1, 3], id: \.self) { minutes in
                    Button {
                        stage = .running(minutes: minutes)
                    } label: {
                        Text(tr("%@ min", "\(minutes)")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .tint(Palette.calm)
                }
            }
            #if os(iOS)
            .padding(24)
            // Centred on the full sheet instead of hugging the top.
            .containerRelativeFrame(.vertical)
            #endif
        }
    }

    private func done(seconds: TimeInterval) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(Palette.calm)
            Text(tr("%@ min of slow breathing", "\(max(1, Int((seconds / 60).rounded())))"))
                .font(.headline)
                .multilineTextAlignment(.center)
            Button(tr("Done")) { dismiss() }
                .buttonStyle(.bordered)
                .tint(Palette.calm)
        }
    }
}

/// The running session. Stopping early still counts the time breathed.
private struct BreathingSession: View {
    let minutes: Int
    let onFinish: (TimeInterval) -> Void

    @State private var inhaling = true
    @State private var expanded = false
    @State private var started = Date.now
    @State private var finished = false

    private let inhale: Double = 4
    private let exhale: Double = 6

    #if os(watchOS)
    private let ballSize: CGFloat = 110
    #else
    private let ballSize: CGFloat = 240
    #endif

    var body: some View {
        VStack(spacing: 10) {
            BreathingBall(expanded: expanded)
                .frame(width: ballSize, height: ballSize)
            Text(inhaling ? tr("Breathe in") : tr("Breathe out"))
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .contentTransition(.opacity)
            Button(tr("End"), role: .cancel) { finish() }
                .font(.footnote)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
        .task {
            started = .now
            let end = started.addingTimeInterval(Double(minutes) * 60)
            while Date.now < end, !Task.isCancelled {
                Haptics.inhale()
                withAnimation(.easeInOut(duration: 0.4)) { inhaling = true }
                withAnimation(.easeInOut(duration: inhale)) { expanded = true }
                try? await Task.sleep(for: .seconds(inhale))
                guard !Task.isCancelled else { return }
                Haptics.exhale()
                withAnimation(.easeInOut(duration: 0.4)) { inhaling = false }
                withAnimation(.easeInOut(duration: exhale)) { expanded = false }
                try? await Task.sleep(for: .seconds(exhale))
            }
            guard !Task.isCancelled else { return }
            Haptics.success()
            finish()
        }
        // Closing the sheet mid-session still counts the time breathed.
        .onDisappear { finish() }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onFinish(Date.now.timeIntervalSince(started))
    }
}

/// Rings that swell on the in-breath and settle on the out-breath.
private struct BreathingBall: View {
    let expanded: Bool

    var body: some View {
        ZStack {
            Circle()
                .stroke(Palette.calm.opacity(0.35), lineWidth: 2)
                .scaleEffect(expanded ? 1 : 0.6)
            Circle()
                .fill(RadialGradient(
                    colors: [Palette.calm, Palette.accent.opacity(0.5)],
                    center: .center, startRadius: 0, endRadius: 130
                ))
                .scaleEffect(expanded ? 0.86 : 0.45)
                .shadow(color: Palette.calm.opacity(0.6), radius: expanded ? 12 : 4)
        }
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
