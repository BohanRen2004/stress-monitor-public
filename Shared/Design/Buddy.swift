import StressCore
import SwiftUI

/// The character's state. Its colour and face say what the app has to say
/// before any text is read.
enum BuddyMood: Hashable, Sendable {
    /// High stress.
    case tense
    /// Moderate stress.
    case uneasy
    /// Low stress.
    case calm
    /// Only for "how do you feel": very good, and down.
    case great, sad
    /// Recovery, always blue so it cannot be mistaken for stress.
    case rested
    /// Sleep.
    case sleepy
    /// Nothing measured, or too long ago to say.
    case unsure

    init(_ level: StressLevel) {
        switch level {
        case .low: self = .calm
        case .moderate: self = .uneasy
        case .high: self = .tense
        }
    }

    init(_ mood: Mood) {
        switch mood {
        case .great: self = .great
        case .good: self = .calm
        case .okay: self = .uneasy
        case .low: self = .sad
        case .rough: self = .tense
        }
    }

    /// Highlight, body and line colours, the same in light and dark mode.
    fileprivate var colors: (light: Color, body: Color, line: Color) {
        switch self {
        case .tense: (Palette.fixed(0xFFB08F), Palette.fixed(0xF4683F), Palette.fixed(0x7A2310))
        case .uneasy: (Palette.fixed(0xFFD98A), Palette.fixed(0xF2AE3A), Palette.fixed(0x6B4208))
        case .calm: (Palette.fixed(0xA9E8CE), Palette.fixed(0x3DB58B), Palette.fixed(0x0D4A36))
        case .great: (Palette.fixed(0xC9F0A0), Palette.fixed(0x6DBB3C), Palette.fixed(0x234A0B))
        case .sad: (Palette.fixed(0xB9CBF7), Palette.fixed(0x6D8CE0), Palette.fixed(0x1B2F6B))
        case .rested: (Palette.fixed(0xA9C6FF), Palette.fixed(0x5B8DF5), Palette.fixed(0x142F6E))
        case .sleepy: (Palette.fixed(0xC4C2FF), Palette.fixed(0x807CE6), Palette.fixed(0x26235F))
        case .unsure: (Palette.fixed(0xE3E3E8), Palette.fixed(0xB2B2BC), Palette.fixed(0x4B4B54))
        }
    }

    fileprivate var hasClosedEyes: Bool { self == .calm || self == .sleepy }
}

/// The app's character: a soft blob with a face, drawn from shapes so it stays
/// sharp at any size.
struct Buddy: View {
    let mood: BuddyMood
    /// Another state's face on this state's colour.
    var face: BuddyMood?
    /// Blinks and breathes a little. For the one big character on a screen.
    var isLively = false
    /// One colour only, for watch faces that tint everything: a faint body
    /// with a solid face, so the face survives the tint.
    var isFlat = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBlinking = false
    @State private var isSwelling = false

    /// Screenshots need the same picture every time.
    private var moves: Bool { isLively && !reduceMotion && !DemoLaunch.isEnabled }

    var body: some View {
        let colors = isFlat ? (light: Color.white.opacity(0.3), body: Color.white.opacity(0.3), line: Color.white) : mood.colors
        let face = face ?? mood
        GeometryReader { proxy in
            // The drawing is 200 units wide.
            let unit = min(proxy.size.width, proxy.size.height) / 200
            let line = StrokeStyle(lineWidth: 6.5 * unit, lineCap: .round, lineJoin: .round)
            ZStack {
                BuddyPiece(kind: .shadow, face: face).fill(.black.opacity(isFlat ? 0 : 0.1))
                ZStack {
                    BuddyPiece(kind: .body, face: face).fill(RadialGradient(
                        colors: [colors.light, colors.body],
                        center: UnitPoint(x: 0.389, y: 0.33),
                        startRadius: 0,
                        endRadius: 133 * unit
                    ))
                    BuddyPiece(kind: .cheeks, face: face).fill(.white.opacity(isFlat ? 0 : 0.28))
                    BuddyPiece(kind: .brows, face: face).stroke(colors.line, style: line)
                    eyes(face, color: colors.line, line: line)
                        .scaleEffect(x: 1, y: isBlinking ? 0.1 : 1, anchor: UnitPoint(x: 0.5, y: 0.51))
                    mouth(face, color: colors.line, line: line)
                }
                .scaleEffect(x: isSwelling ? 0.985 : 1, y: isSwelling ? 1.025 : 1, anchor: UnitPoint(x: 0.5, y: 0.9))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
        .task(id: moves) { await live() }
    }

    @ViewBuilder
    private func eyes(_ face: BuddyMood, color: Color, line: StrokeStyle) -> some View {
        if face.hasClosedEyes {
            BuddyPiece(kind: .eyes, face: face).stroke(color, style: line)
        } else {
            BuddyPiece(kind: .eyes, face: face).fill(color)
        }
    }

    @ViewBuilder
    private func mouth(_ face: BuddyMood, color: Color, line: StrokeStyle) -> some View {
        if face == .great || face == .sleepy {
            BuddyPiece(kind: .mouth, face: face).fill(color)
        } else {
            BuddyPiece(kind: .mouth, face: face).stroke(color, style: line)
        }
    }

    private func live() async {
        guard moves else {
            withAnimation(.default) { isSwelling = false }
            return
        }
        withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { isSwelling = true }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Double.random(in: 2.5...5)))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.08)) { isBlinking = true }
            try? await Task.sleep(for: .milliseconds(110))
            withAnimation(.easeOut(duration: 0.1)) { isBlinking = false }
        }
    }
}

/// One part of the drawing, in a 200 x 200 box.
private struct BuddyPiece: Shape {
    enum Kind { case shadow, body, cheeks, brows, eyes, mouth }

    let kind: Kind
    let face: BuddyMood

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        return drawing.applying(CGAffineTransform(scaleX: side / 200, y: side / 200))
    }

    private var drawing: Path {
        var path = Path()
        switch kind {
        case .shadow:
            path.addEllipse(in: CGRect(x: 38, y: 175, width: 124, height: 18))
        case .body:
            path.move(to: point(100, 26))
            path.addCurve(to: point(177, 94), control1: point(138, 26), control2: point(167, 50))
            path.addCurve(to: point(100, 180), control1: point(188, 146), control2: point(164, 180))
            path.addCurve(to: point(23, 94), control1: point(36, 180), control2: point(12, 146))
            path.addCurve(to: point(100, 26), control1: point(33, 50), control2: point(62, 26))
            path.closeSubpath()
        case .cheeks:
            path.addEllipse(in: CGRect(x: 41, y: 116, width: 26, height: 16))
            path.addEllipse(in: CGRect(x: 133, y: 116, width: 26, height: 16))
        case .brows:
            switch face {
            case .tense:
                addLine(&path, 58, 92, 82, 81)
                addLine(&path, 142, 92, 118, 81)
            case .sad:
                addLine(&path, 60, 88, 80, 82)
                addLine(&path, 140, 88, 120, 82)
            default: break
            }
        case .eyes:
            switch face {
            case .tense: addDots(&path, 76, 124, y: 107)
            case .uneasy: addDots(&path, 76, 124, y: 100)
            case .great: addDots(&path, 74, 126, y: 98)
            case .sad: addDots(&path, 76, 124, y: 104)
            case .rested: addDots(&path, 74, 126, y: 100)
            case .unsure: addDots(&path, 84, 134, y: 100)
            case .calm:
                addCurve(&path, from: point(64, 102), by: point(75, 113), to: point(86, 102))
                addCurve(&path, from: point(114, 102), by: point(125, 113), to: point(136, 102))
            case .sleepy:
                addCurve(&path, from: point(62, 104), by: point(73, 113), to: point(84, 104))
                addCurve(&path, from: point(116, 104), by: point(127, 113), to: point(138, 104))
            }
        case .mouth:
            switch face {
            case .tense:
                path.move(to: point(80, 138))
                path.addQuadCurve(to: point(93.5, 138), control: point(87, 128))
                path.addQuadCurve(to: point(107, 138), control: point(100, 148))
                path.addQuadCurve(to: point(120.5, 138), control: point(114, 128))
            case .uneasy: addLine(&path, 84, 132, 116, 132)
            case .calm: addCurve(&path, from: point(80, 126), by: point(100, 146), to: point(120, 126))
            case .great:
                path.move(to: point(75, 118))
                path.addLine(to: point(125, 118))
                path.addQuadCurve(to: point(100, 152), control: point(123, 152))
                path.addQuadCurve(to: point(75, 118), control: point(77, 152))
                path.closeSubpath()
            case .sad: addCurve(&path, from: point(82, 140), by: point(100, 124), to: point(118, 140))
            case .rested: addCurve(&path, from: point(76, 122), by: point(100, 148), to: point(124, 122))
            case .sleepy: path.addEllipse(in: CGRect(x: 92, y: 125, width: 16, height: 18))
            case .unsure: addLine(&path, 92, 134, 114, 134)
            }
        }
        return path
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private func addLine(_ path: inout Path, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
        path.move(to: point(x1, y1))
        path.addLine(to: point(x2, y2))
    }

    private func addCurve(_ path: inout Path, from start: CGPoint, by control: CGPoint, to end: CGPoint) {
        path.move(to: start)
        path.addQuadCurve(to: end, control: control)
    }

    private func addDots(_ path: inout Path, _ left: CGFloat, _ right: CGFloat, y: CGFloat) {
        for x in [left, right] {
            path.addEllipse(in: CGRect(x: x - 6.5, y: y - 6.5, width: 13, height: 13))
        }
    }
}

/// The colours of a whole screen. The background follows the character, so the
/// state reads from across the room.
struct Theme: Sendable {
    let background: Color
    /// Headlines, buttons and names.
    let ink: Color
    /// Supporting text.
    let sub: Color
    /// Thin lines between rows, and empty bars.
    let line: Color
    /// Dark in light mode too.
    var isAlwaysDark = false

    private init(_ background: (UInt32, UInt32), _ ink: (UInt32, UInt32), _ sub: (UInt32, UInt32), _ line: (UInt32, UInt32),
                 isAlwaysDark: Bool = false) {
        self.background = Palette.adaptive(light: background.0, dark: background.1)
        self.ink = Palette.adaptive(light: ink.0, dark: ink.1)
        self.sub = Palette.adaptive(light: sub.0, dark: sub.1)
        self.line = Palette.adaptive(light: line.0, dark: line.1)
        self.isAlwaysDark = isAlwaysDark
    }

    static let tense = Theme((0xFFE1D6, 0x1C0F0B), (0x3A1409, 0xFFEDE6), (0x7A4030, 0xD3A898), (0xF3C8B8, 0x40271F))
    static let uneasy = Theme((0xFFF0CF, 0x1A1307), (0x402706, 0xFFF3DC), (0x75521A, 0xD2B98A), (0xEDD9AC, 0x3D2F14))
    static let calm = Theme((0xD8F5E8, 0x081A13), (0x0D3B2C, 0xE3F8EF), (0x2E6652, 0x9CCAB6), (0xB4DFCC, 0x1B3A2E))
    static let rested = Theme((0xE2EBFF, 0x0B1226), (0x14254F, 0xE6EDFF), (0x45588C, 0xA5B6DD), (0xC5D3F2, 0x212E50))
    static let night = Theme((0x1D1E4A, 0x1D1E4A), (0xFFFFFF, 0xFFFFFF), (0xBFC1EC, 0xBFC1EC), (0x3A3C74, 0x3A3C74), isAlwaysDark: true)
    static let unsure = Theme((0xECECF0, 0x151518), (0x33333A, 0xF0F0F3), (0x5F5F68, 0xB0B0B8), (0xD5D5DC, 0x33333A))
    static let plain = Theme((0xFFFFFF, 0x141211), (0x26201E, 0xF7F2F0), (0x6B625F, 0xB5ABA7), (0xEDE8E6, 0x322D2B))

    static func level(_ level: StressLevel) -> Theme {
        switch level {
        case .low: .calm
        case .moderate: .uneasy
        case .high: .tense
        }
    }
}

extension StressLevel {
    /// The state in one word, under a small character.
    var word: String {
        switch self {
        case .low: tr("Calm")
        case .moderate: tr("A bit stressed")
        case .high: tr("Stressed")
        }
    }

    /// A pale fill of the state's colour, for the columns characters stand on.
    var pale: Color {
        switch self {
        case .low: Palette.adaptive(light: 0xD8F5E8, dark: 0x1B4636)
        case .moderate: Palette.adaptive(light: 0xFFE2A3, dark: 0x57421A)
        case .high: Palette.adaptive(light: 0xFFC9B5, dark: 0x5E2D1D)
        }
    }

    /// A solid fill of the state's colour, for bars and points.
    var solid: Color {
        switch self {
        case .low: Palette.fixed(0x3DB58B)
        case .moderate: Palette.fixed(0xF2AE3A)
        case .high: Palette.fixed(0xF4683F)
        }
    }
}
