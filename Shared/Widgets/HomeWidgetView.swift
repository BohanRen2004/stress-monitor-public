#if os(iOS)
import StressCore
import SwiftUI

/// The Home Screen widget: the face, a word, and when it was measured. The
/// wide one adds where that is next to your usual. Also drawn inside the app,
/// to show what adding the widget gets you.
struct HomeWidgetView: View {
    enum Size { case small, medium }

    /// Opened by a tap on any iPhone widget.
    static let todayURL = URL(string: "phewy://today")!

    /// Nil when nothing was measured today.
    let snapshot: StressSnapshot?
    let now: Date
    let size: Size
    /// The Home Screen is set to one colour, so colours mean nothing.
    var isTinted = false

    /// An old reading does not pass for "now": the character turns grey.
    private var fresh: StressSnapshot? { snapshot?.fresh(at: now) }

    var theme: Theme { fresh.map { .level($0.level) } ?? .unsure }

    var body: some View {
        Group {
            switch size {
            case .small: small
            case .medium: medium
            }
        }
        // The system decides how big a widget is, so text cannot grow freely.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var small: some View {
        VStack(spacing: 2) {
            buddy
            title(fresh?.level.word, size: 21)
            measured
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var medium: some View {
        HStack(spacing: 16) {
            buddy.frame(width: 112)
            VStack(alignment: .leading, spacing: 2) {
                title(fresh?.level.headline, size: 22)
                if let fresh {
                    Text(StressScale.comparison(fresh.value))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    // Its bands are told apart by colour only.
                    if !isTinted {
                        StressScale(value: fresh.value, theme: theme, isCompact: true).padding(.top, 4)
                    }
                }
                measured
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }

    private var buddy: some View {
        Buddy(mood: fresh.map { BuddyMood($0.level) } ?? .unsure, isFlat: isTinted)
    }

    private func title(_ state: String?, size: CGFloat) -> some View {
        Text(state ?? tr("Not measured"))
            .font(.system(size: size, weight: .heavy))
            .foregroundStyle(theme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var measured: some View {
        Text(snapshot.map { tr("Measured at %@", $0.date.formatted(.dateTime.hour().minute().locale(L10n.locale))) }
             ?? tr("Wear your watch and sit still"))
            .font(.caption)
            .foregroundStyle(theme.sub)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
    }
}
#endif
