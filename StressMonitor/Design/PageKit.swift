import StressCore
import SwiftUI

// The building blocks every iPhone screen is made of: a coloured page, one big
// headline, one button and plain rows. No cards.

// MARK: - Navigation

enum AppTab: String, CaseIterable {
    case today, trends, body

    var title: String {
        switch self {
        case .today: tr("Today")
        case .trends: tr("Trends")
        case .body: tr("Body")
        }
    }

    var systemImage: String {
        switch self {
        case .today: "sun.max"
        case .trends: "chart.bar"
        case .body: "heart"
        }
    }
}

/// Every screen that opens on top of a tab.
enum Screen: String, Hashable {
    // Today
    case why, day, feel, feelings, breathe, measure, talk
    // Trends
    case week, month, months, impact
    // Body
    case recovery, hrv, sleep, activity, heart, bodyAge, journal
}

/// Where the iPhone app is.
@MainActor
@Observable
final class AppRouter {
    var tab: AppTab = DemoLaunch.tab.flatMap(AppTab.init(rawValue:)) ?? .today {
        didSet { if tab != oldValue { path = [] } }
    }
    var path: [Screen] = DemoLaunch.isEnabled ? DemoLaunch.screen.flatMap(Screen.init(rawValue:)).map { [$0] } ?? [] : []
    var showsSettings = false
    /// The day the day screen shows. Nil is today.
    var day: Date? = DemoLaunch.daysAgo.flatMap { Calendar.current.date(byAdding: .day, value: -$0, to: .now) }

    func open(_ screen: Screen) { path.append(screen) }
    func openDay(_ day: Date?) {
        self.day = day
        open(.day)
    }
    func back() { _ = path.popLast() }
}

// MARK: - Pages

/// A tab's first screen: settings at the top right, the three tabs at the
/// bottom, and the content filling what is between them.
struct RootPage<Content: View>: View {
    @Environment(AppRouter.self) private var router
    let theme: Theme
    let refresh: () async -> Void
    /// Gets the room there is, so the character can shrink on a small iPhone.
    @ViewBuilder let content: (CGSize) -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button { router.showsSettings = true } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(theme.sub)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Settings"))
            }
            .padding(.trailing, 14)

            GeometryReader { proxy in
                ScrollView {
                    content(proxy.size)
                        .padding(.horizontal, 24)
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .top)
                }
                .refreshable { await refresh() }
            }

            tabs
        }
        .background(theme.background.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.3), value: router.tab)
        .navigationTitle(router.tab.title)
        .toolbar(.hidden, for: .navigationBar)
    }

    private var tabs: some View {
        HStack {
            ForEach(AppTab.allCases, id: \.self) { tab in
                let isSelected = tab == router.tab
                Button { router.tab = tab } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.systemImage)
                            .symbolVariant(isSelected ? .fill : .none)
                            .font(.system(size: 21, weight: .semibold))
                            .frame(height: 24)
                        Text(tab.title).font(.footnote.weight(isSelected ? .heavy : .medium))
                    }
                    .foregroundStyle(isSelected ? theme.ink : theme.sub)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
    }
}

/// A screen opened from a tab. The system back button and the swipe back stay.
struct DetailPage<Content: View>: View {
    let theme: Theme
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            content
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity)
        }
        .detailBar(theme)
    }
}

extension View {
    /// The page colour behind the content and the navigation bar.
    func detailBar(_ theme: Theme) -> some View {
        self
            .background(theme.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            // Shows only once content scrolls under the bar, so a page at
            // rest has no line across it.
            .toolbarBackground(theme.background, for: .navigationBar)
            .toolbarColorScheme(theme.isAlwaysDark ? .dark : nil, for: .navigationBar)
    }
}

// MARK: - Pieces

/// The one big sentence of a screen, with an optional line under it.
struct Headline: View {
    let title: String
    var detail: String?
    var size: CGFloat = 36
    let theme: Theme

    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.system(size: size * min(scale, 1.4), weight: .heavy))
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.body)
                    .foregroundStyle(theme.sub)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

/// The one button of a screen.
struct MainButton: View {
    let title: String
    let theme: Theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(theme.background)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .frame(maxWidth: 300, minHeight: 58)
                .background(theme.ink, in: RoundedRectangle(cornerRadius: 29, style: .continuous))
        }
        .buttonStyle(Press())
    }
}

/// Sinks a little under the finger.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

/// The second choice on a screen: underlined text.
struct TextLink: View {
    let title: String
    let theme: Theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.bold))
                .underline()
                .foregroundStyle(theme.ink)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(Press())
    }
}

/// A second choice that has to be seen as a button: a pale capsule with a
/// picture of what it does.
struct PillButton: View {
    let title: String
    let systemImage: String
    let theme: Theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage).font(.body.weight(.semibold))
                Text(title).font(.callout.weight(.bold)).minimumScaleFactor(0.75)
            }
            .foregroundStyle(theme.ink)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(theme.line, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(Press())
    }
}

/// Where you are between relaxed and tense, and where you usually are.
struct StressScale: View {
    /// 0...100. Nil leaves the bar grey: the last reading is too old to
    /// point at.
    let value: Int?
    /// Where your own usual sits.
    let usual: Int
    let theme: Theme

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { proxy in
                let width = proxy.size.width
                let room = width - 8
                ZStack(alignment: .leading) {
                    HStack(spacing: 4) {
                        // The bands of `StressLevel`: under 40, under 70, the rest.
                        band(.low).frame(width: room * 0.4)
                        band(.moderate).frame(width: room * 0.3)
                        band(.high).frame(width: room * 0.3)
                    }
                    Capsule()
                        .fill(theme.ink)
                        .frame(width: 4, height: 24)
                        .offset(x: width * CGFloat(usual) / 100 - 2)
                    if let value {
                        Circle()
                            .fill(.white)
                            .overlay { Circle().strokeBorder(theme.ink, lineWidth: 7) }
                            .frame(width: 26, height: 26)
                            .offset(x: min(max(width * CGFloat(value) / 100 - 13, 0), width - 26))
                    }
                }
                .frame(height: 26)
            }
            .frame(height: 26)
            GeometryReader { proxy in
                Text(tr("Your usual"))
                    .fontWeight(.bold)
                    .foregroundStyle(theme.ink)
                    .fixedSize()
                    .position(x: proxy.size.width * CGFloat(usual) / 100, y: proxy.size.height / 2)
                HStack {
                    Text(tr("Relaxed"))
                    Spacer()
                    Text(tr("Tense"))
                }
                .foregroundStyle(theme.sub)
                .frame(height: proxy.size.height)
            }
            .font(.subheadline)
            .frame(height: 22)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Stress"))
        .accessibilityValue(value.map { tr("%@ of 100", "\($0)") } ?? tr("Not measured"))
    }

    private func band(_ level: StressLevel) -> some View {
        Capsule().fill(value == nil ? theme.line : level.solid).frame(height: 14)
    }
}

/// A row that opens another screen: what it is, and the answer already.
struct LinkRow: View {
    let title: String
    var value: String = ""
    let theme: Theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title).font(.body.weight(.bold)).foregroundStyle(theme.ink)
                Spacer(minLength: 8)
                Text(value).font(.callout).foregroundStyle(theme.sub).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(theme.ink.opacity(0.6))
            }
            .padding(.vertical, 6)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(Press())
    }
}

/// A plain row: a name and its value, with an optional line of explanation.
struct FactRow: View {
    let title: String
    let value: String
    var detail: String?
    let theme: Theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).font(.body.weight(.bold)).foregroundStyle(theme.ink)
                Spacer(minLength: 8)
                Text(value).font(.callout.monospacedDigit()).foregroundStyle(theme.sub).multilineTextAlignment(.trailing)
            }
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(theme.sub)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 15)
        .accessibilityElement(children: .combine)
    }
}

/// A finding: a short bold sentence and what it means.
struct Finding: View {
    let title: String
    let detail: String
    let theme: Theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.weight(.heavy)).foregroundStyle(theme.ink)
            Text(detail).font(.body).foregroundStyle(theme.sub).lineSpacing(3)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 20)
        .accessibilityElement(children: .combine)
    }
}

/// How much of something so far, next to a usual day.
struct GoalRow: View {
    let title: String
    let value: String
    /// "usually 5,600". Nil when nothing is known yet; then there is no bar.
    let usual: String?
    let fraction: Double?
    let tint: Color
    let theme: Theme

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.body.weight(.bold)).foregroundStyle(theme.ink)
                Spacer(minLength: 8)
                Text(value).font(.body.weight(.bold)).foregroundStyle(theme.ink)
                if let usual { Text(usual).font(.callout).foregroundStyle(theme.sub) }
            }
            .monospacedDigit()
            if let fraction {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.line)
                        Capsule().fill(tint).frame(width: max(12, proxy.size.width * min(max(fraction, 0), 1)))
                    }
                }
                .frame(height: 12)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// The small print at the end of a screen.
struct SmallPrint: View {
    let text: String
    let theme: Theme

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(theme.sub)
            .multilineTextAlignment(.center)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }
}

struct RowLine: View {
    let theme: Theme
    var body: some View { Rectangle().fill(theme.line).frame(height: 1.5) }
}

/// A small character with a name and a word under it.
struct SmallBuddy: View {
    let mood: BuddyMood
    let title: String
    let word: String
    let theme: Theme

    var body: some View {
        VStack(spacing: 2) {
            Buddy(mood: mood).frame(width: 62, height: 62)
            Text(title).font(.callout.weight(.bold)).foregroundStyle(theme.ink)
            Text(word).font(.subheadline).foregroundStyle(theme.sub)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// How full something is, with both ends named, so nobody has to know whether
/// more is better.
struct EndsBar: View {
    let fraction: Double
    let low: String
    let high: String
    let tint: Color
    let theme: Theme
    /// A stretch to aim for.
    var target: ClosedRange<Double>?

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.line)
                    if let target {
                        Capsule()
                            .fill(tint.opacity(0.35))
                            .frame(width: max(14, width * (target.upperBound - target.lowerBound)))
                            .offset(x: width * target.lowerBound)
                    }
                    Capsule()
                        .fill(tint)
                        .frame(width: max(14, width * min(max(fraction, 0), 1)))
                }
            }
            .frame(height: 14)
            HStack {
                Text(low)
                Spacer()
                Text(high)
            }
            .font(.subheadline)
            .foregroundStyle(theme.sub)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(low) – \(high)")
        .accessibilityValue("\(Int((min(max(fraction, 0), 1) * 100).rounded()))%")
    }
}

/// How a whole splits into parts: one bar, then each part named.
struct PartsBar: View {
    struct Part: Identifiable {
        let name: String
        let value: Double
        let text: String
        let color: Color
        var id: String { name }
    }

    let parts: [Part]
    let theme: Theme

    var body: some View {
        let shown = parts.filter { $0.value > 0 }
        let total = max(shown.map(\.value).reduce(0, +), 1)
        VStack(spacing: 18) {
            GeometryReader { proxy in
                let room = proxy.size.width - 4 * CGFloat(max(shown.count - 1, 0))
                HStack(spacing: 4) {
                    ForEach(shown) { part in
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(part.color)
                            .frame(width: max(4, room * part.value / total))
                    }
                }
            }
            .frame(height: 22)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16, alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 14) {
                ForEach(parts) { part in
                    HStack(spacing: 8) {
                        Circle().fill(part.color).frame(width: 12, height: 12)
                        Text(part.name).font(.callout.weight(.bold)).foregroundStyle(theme.ink)
                        Text(part.text).font(.footnote).foregroundStyle(theme.sub)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// A screen with nothing to show yet: the grey character, why, and what to do.
struct WaitingContent: View {
    let title: String
    let detail: String
    var button: String?
    var action: () -> Void = {}
    /// A second choice under the button.
    var link: String?
    var linkAction: () -> Void = {}
    /// How far getting to know someone has come, 0...1.
    var progress: Double?
    let size: CGSize

    var body: some View {
        VStack(spacing: 0) {
            Headline(title: title, detail: detail, size: 38, theme: .unsure)
            if let progress {
                EndsBar(fraction: progress, low: tr("Just met"), high: tr("I know you"), tint: Theme.unsure.sub, theme: .unsure)
                    .padding(.top, 20)
            }
            Spacer(minLength: 16)
            Buddy(mood: .unsure, isLively: true)
                .frame(width: min(240, size.height * 0.4), height: min(240, size.height * 0.4))
            Spacer(minLength: 16)
            if let button {
                MainButton(title: button, theme: .unsure, action: action).padding(.bottom, link == nil ? 24 : 8)
            }
            if let link {
                TextLink(title: link, theme: .unsure, action: linkAction).padding(.bottom, 16)
            }
        }
        .frame(minHeight: size.height)
    }
}

/// "9 in the morning", "2 in the afternoon".
func hourName(_ hour: Int) -> String {
    switch hour {
    case 0: tr("midnight")
    case 1..<5: tr("%@ at night", "\(hour)")
    case 5..<12: tr("%@ in the morning", "\(hour)")
    case 12: tr("noon")
    case 13..<18: tr("%@ in the afternoon", "\(hour - 12)")
    default: tr("%@ in the evening", "\(hour - 12)")
    }
}
