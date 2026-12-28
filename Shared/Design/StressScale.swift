import StressCore
import SwiftUI

/// Where you are between relaxed and tense, and where you usually are.
struct StressScale: View {
    /// The score of a reading that is exactly as usual.
    static let usualScore = Int(StressScorer.Config().scoreAtBaseline)

    /// The position in words.
    static func comparison(_ value: Int) -> String {
        switch value - usualScore {
        case ..<(-10): tr("Calmer than usual")
        case ...10: tr("About the same as usual")
        case ...25: tr("More stressed than usual")
        default: tr("Much more stressed than usual")
        }
    }

    /// 0...100. Nil leaves the bar grey: the last reading is too old to
    /// point at.
    let value: Int?
    let theme: Theme
    /// Only names your usual. In a widget the ends would run into it.
    var isCompact = false

    var body: some View {
        VStack(spacing: isCompact ? 2 : 8) {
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
                        .offset(x: width * CGFloat(Self.usualScore) / 100 - 2)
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
                Text(tr("Usual"))
                    .fontWeight(.bold)
                    .foregroundStyle(theme.ink)
                    .fixedSize()
                    .position(x: proxy.size.width * CGFloat(Self.usualScore) / 100, y: proxy.size.height / 2)
                if !isCompact {
                    HStack {
                        Text(tr("Calm"))
                        Spacer()
                        Text(tr("Stressed"))
                    }
                    .foregroundStyle(theme.sub)
                    .frame(height: proxy.size.height)
                }
            }
            .font(isCompact ? .caption : .subheadline)
            .frame(height: isCompact ? 16 : 22)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Stress"))
        .accessibilityValue(value.map { tr("%@ out of 100", "\($0)") } ?? tr("No reading"))
    }

    private func band(_ level: StressLevel) -> some View {
        Capsule().fill(value == nil ? theme.line : level.solid).frame(height: 14)
    }
}
