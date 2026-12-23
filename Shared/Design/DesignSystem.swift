import SwiftUI

// Shared building blocks for the iPhone and Watch screens, so every tab uses
// the same cards, headers, dials and meters.

// MARK: - Card

extension View {
    /// A rounded surface that groups one topic on a screen.
    func card(padding: CGFloat = 18) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.04), radius: 10, y: 4)
    }

    /// The tinted background used behind every tab.
    func screenBackground() -> some View {
        background(Palette.background.ignoresSafeArea())
    }
}

// MARK: - Header

/// The title row of a card: a tinted symbol, a title and optional trailing text.
struct SectionHeader: View {
    let title: String
    let systemImage: String
    var tint: Color = Palette.accent
    var trailing: String?

    var body: some View {
        HStack(spacing: 10) {
            IconBadge(systemImage: systemImage, tint: tint)
            Text(title).font(.headline)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

/// A symbol on a soft tinted circle.
struct IconBadge: View {
    let systemImage: String
    var tint: Color = Palette.accent
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.15), in: Circle())
    }
}

/// A small rounded label, e.g. a stress level or "Beta".
struct Pill: View {
    let text: String
    var tint: Color = Palette.accent
    var systemImage: String?

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .foregroundStyle(tint)
        .background(tint.opacity(0.15), in: Capsule())
    }
}

// MARK: - Dials and meters

/// A 270° gauge, open at the bottom, with a gradient that fills to `fraction`
/// and a knob at the current value. The center shows any content.
struct ScoreDial<Center: View>: View {
    let fraction: Double
    var gradient: Gradient
    var lineWidth: CGFloat = 16
    var dimmed = false
    /// What the empty and the full end mean, written under them: a high value
    /// is good on one dial and bad on another.
    var ends: (low: String, high: String)?
    @ViewBuilder var center: Center

    private let sweep = 0.75

    var body: some View {
        let value = min(max(fraction, 0), 1)
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let radius = (side - lineWidth) / 2
            let angle = Angle.degrees(135 + 270 * value)
            ZStack {
                // Inset so the stroke's centerline sits on `radius`, where the knob is.
                Circle()
                    .inset(by: lineWidth / 2)
                    .trim(from: 0, to: sweep)
                    .stroke(Palette.track, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle()
                    .inset(by: lineWidth / 2)
                    .trim(from: 0, to: sweep * value)
                    .stroke(
                        AngularGradient(gradient: gradient, center: .center, startAngle: .zero, endAngle: .degrees(270)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(135))
                    .saturation(dimmed ? 0 : 1)
                    .opacity(dimmed ? 0.5 : 1)
                Circle()
                    .fill(.white)
                    .frame(width: lineWidth * 0.62, height: lineWidth * 0.62)
                    .shadow(color: .black.opacity(0.25), radius: 2)
                    .offset(x: radius * cos(angle.radians), y: radius * sin(angle.radians))
                    .opacity(dimmed ? 0 : 1)
                if let ends {
                    // Both ends sit at 45° below the middle.
                    let x = radius * 0.707
                    let y = radius * 0.707 + lineWidth / 2 + 12
                    endLabel(ends.low).offset(x: -x, y: y)
                    endLabel(ends.high).offset(x: x, y: y)
                }
                center
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func endLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// The middle of a dial: the result in words first, the number second, so
/// nobody has to know whether a high number is good or bad.
struct DialReading: View {
    let title: String
    let headline: String
    let tint: Color
    var value: String?

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(headline)
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            if let value {
                Text(value)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
        .frame(width: 150)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .combine)
    }
}

/// A full ring that fills clockwise from the top.
struct ProgressRing<Center: View>: View {
    let fraction: Double
    var tint: Color
    var lineWidth: CGFloat = 7
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            center
        }
    }
}

/// A horizontal capsule meter.
struct Meter: View {
    let fraction: Double
    var tint: Color = Palette.accent
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                Capsule()
                    .fill(tint)
                    .frame(width: max(height, proxy.size.width * min(max(fraction, 0), 1)))
                    .opacity(fraction > 0 ? 1 : 0)
            }
        }
        .frame(height: height)
    }
}
