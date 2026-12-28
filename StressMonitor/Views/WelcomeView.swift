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

    private var theme: Theme {
        switch page {
        case 0: .tense
        case 1: .calm
        default: .rested
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            TabView(selection: $page) {
                WelcomePage(
                    title: tr("My face shows your stress"),
                    message: tr("One look tells you if you’re stressed or calm, and when it’s time for a break."),
                    theme: .tense
                ) {
                    HStack(alignment: .bottom, spacing: 0) {
                        SmallBuddy(mood: .calm, title: tr("Calm"), word: "", theme: .tense)
                        Buddy(mood: .tense, isLively: true).frame(width: 170, height: 170)
                        SmallBuddy(mood: .uneasy, title: tr("A bit stressed"), word: "", theme: .tense)
                    }
                }.tag(0)
                WelcomePage(
                    title: tr("Just wear your watch"),
                    message: tr("It takes readings on its own while you sit still. Give me about 7 days to get to know you, and then you’ll see your stress here."),
                    theme: .calm
                ) {
                    Buddy(mood: .calm, isLively: true).frame(width: 230, height: 230)
                }.tag(1)
                WelcomePage(
                    title: tr("Your data stays yours"),
                    message: tr("Next, your iPhone will ask what I can read. Please turn everything on, because I can’t see what’s off. If it asks how far back, choose all of it. No account, no uploads."),
                    theme: .rested
                ) {
                    Buddy(mood: .rested, isLively: true).frame(width: 230, height: 230)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 54))
                                .foregroundStyle(Theme.rested.ink)
                                .padding(.trailing, 8)
                                .accessibilityHidden(true)
                        }
                }.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 8) {
                ForEach(0..<Self.pageCount, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? theme.ink : theme.line)
                        .frame(width: index == page ? 20 : 8, height: 8)
                }
            }
            .padding(.bottom, 8)
            .accessibilityHidden(true)

            MainButton(title: isLastPage ? tr("Continue") : tr("Next"), theme: theme, action: next)
                .disabled(isAsking)
                .padding(.bottom, 16)
        }
        .background(theme.background.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.35), value: page)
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

private struct WelcomePage<Picture: View>: View {
    let title: String
    let message: String
    let theme: Theme
    @ViewBuilder let picture: Picture

    var body: some View {
        // Scrolls only when large text makes the page taller than the screen.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }

    private var content: some View {
        VStack(spacing: 32) {
            picture
            Headline(title: title, detail: message, size: 38, theme: theme)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
    }
}
