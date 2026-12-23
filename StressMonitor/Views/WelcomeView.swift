import SwiftUI

/// The first thing a new user sees: what the app does, what it needs and
/// where the data stays. Only then does the system ask for Health access, so
/// nobody meets a long permission sheet without knowing why.
struct WelcomeView: View {
    let onDone: () -> Void
    @State private var page: Int
    @State private var isAsking = false

    private static let pageCount = 3

    init(startPage: Int = 0, onDone: @escaping () -> Void) {
        self.onDone = onDone
        _page = State(initialValue: min(max(startPage, 0), Self.pageCount - 1))
    }

    private var isLastPage: Bool { page == Self.pageCount - 1 }

    var body: some View {
        VStack(spacing: 16) {
            TabView(selection: $page) {
                WelcomePage(
                    systemImage: "waveform.path.ecg",
                    tint: Palette.accent,
                    title: tr("See your stress at a glance"),
                    message: tr("Open the app and it tells you in plain words whether your stress is high right now, and when it is time for a break.")
                ).tag(0)
                WelcomePage(
                    systemImage: "applewatch",
                    tint: Palette.sleep,
                    title: tr("Just wear your Apple Watch"),
                    message: tr("It measures by itself while you sit still. The app first needs about 7 days to learn what is usual for you. After that, your stress shows up on its own.")
                ).tag(1)
                WelcomePage(
                    systemImage: "lock.fill",
                    tint: Palette.good,
                    title: tr("Your data stays with you"),
                    message: tr("Next, your iPhone asks which health data the app may read. Please turn everything on: whatever is off stays empty in the app. There is no account, and nothing is uploaded.")
                ).tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            // The system dots mark the current page in white, which vanishes
            // on this light background.
            HStack(spacing: 8) {
                ForEach(0..<Self.pageCount, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? Palette.accent : Color.secondary.opacity(0.35))
                        .frame(width: index == page ? 20 : 8, height: 8)
                }
            }
            .animation(.snappy, value: page)
            .padding(.bottom, 8)
            .accessibilityHidden(true)

            Button(action: next) {
                Text(isLastPage ? tr("Continue") : tr("Next"))
                    .font(.headline)
                    // The accent is bright in dark mode, so the text turns dark there.
                    .foregroundStyle(Palette.adaptive(light: 0xFFFFFF, dark: 0x06231F))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Palette.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isAsking)
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .screenBackground()
    }

    private func next() {
        guard isLastPage else {
            withAnimation { page += 1 }
            return
        }
        guard !DemoLaunch.isEnabled else { return onDone() }
        isAsking = true
        Task {
            // Whatever the answer, the app opens; the screens explain missing data.
            try? await HealthKitService.shared.requestAuthorization(additional: TodayHealthService.readTypes)
            onDone()
        }
    }
}

private struct WelcomePage: View {
    let systemImage: String
    let tint: Color
    let title: String
    let message: String

    var body: some View {
        // Scrolls only when large text makes the page taller than the screen.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }

    private var content: some View {
        VStack(spacing: 20) {
            IconBadge(systemImage: systemImage, tint: tint, size: 112)
                .padding(.bottom, 12)
                .accessibilityHidden(true)
            Text(title)
                .font(.title.weight(.bold))
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
    }
}
