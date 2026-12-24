import SwiftUI

/// A person's picture in a group chat: a cat's face on a tinted circle. The server names the tint and the fur
/// ("sage-ginger"); the app draws it, so no image is ever uploaded.
struct PeopleCatPicture: View {
    enum Size {
        /// Beside a message.
        case message
        /// A row in a list of people.
        case row
        /// One of the cats standing for "a group" over a sheet's words.
        case group
        /// The person's own picture on the join and profile screens.
        case hero

        var points: CGFloat {
            switch self {
            case .message: SenkoIconSize.display
            case .row: SenkoControl.hitArea - SenkoSpace.s4
            case .group: SenkoIconSize.hero + SenkoSpace.s16
            case .hero: SenkoIconSize.hero * 2
            }
        }
    }

    let cat: String
    var size: Size = .row
    /// Shows the dot that says this person has the app open.
    var online = false

    static func tint(_ name: String) -> Color {
        switch name {
        case "lilac": SenkoColor.lilac
        case "peach": SenkoColor.peach
        case "sand": SenkoColor.sand
        default: SenkoColor.sage
        }
    }

    /// The fur and the face drawn on it (eyes, nose, outline).
    static func fur(_ name: String) -> (coat: Color, face: Color) {
        switch name {
        // style: exception (Brand marks and mascot: the cat picture's fur colours are part of the drawing)
        case "cream": (Color(red: 0.95, green: 0.87, blue: 0.71), dark)
        // style: exception (Brand marks and mascot: the cat picture's fur colours are part of the drawing)
        case "grey": (Color(red: 0.62, green: 0.61, blue: 0.59), dark)
        // style: exception (Brand marks and mascot: the cat picture's fur colours are part of the drawing)
        case "ginger": (Color(red: 0.86, green: 0.55, blue: 0.27), dark)
        // style: exception (Brand marks and mascot: the cat picture's fur colours are part of the drawing)
        case "black": (dark, Color(red: 0.97, green: 0.95, blue: 0.91))
        // style: exception (Brand marks and mascot: the cat picture's fur colours are part of the drawing)
        default: (Color(red: 1, green: 0.99, blue: 0.96), dark)
        }
    }

    // style: exception (Brand marks and mascot: the cat picture's fur colours are part of the drawing)
    private static let dark = Color(red: 0.2, green: 0.18, blue: 0.15)

    var body: some View {
        let parts = PeopleCat.parts(cat)
        let fur = Self.fur(parts.fur)
        Canvas { context, canvas in
            let side = min(canvas.width, canvas.height)
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * side, y: y * side) }
            context.fill(Path(ellipseIn: CGRect(x: 0, y: 0, width: side, height: side)), with: .color(Self.tint(parts.tint)))
            // A black cat is outlined in its face colour, so it still reads on a dark tint.
            let outline = GraphicsContext.Shading.color(parts.fur == "black" ? fur.face.opacity(SenkoOpacity.disabled) : Self.dark.opacity(SenkoOpacity.toneFill))
            let line = max(side * 0.012, 0.5)
            // The ears first, then the head over where they join it.
            for mirror in [false, true] {
                func x(_ value: CGFloat) -> CGFloat { mirror ? 1 - value : value }
                var ear = Path()
                ear.move(to: point(x(0.23), 0.52))
                ear.addLine(to: point(x(0.25), 0.2))
                ear.addLine(to: point(x(0.5), 0.4))
                ear.closeSubpath()
                context.fill(ear, with: .color(fur.coat))
                context.stroke(ear, with: outline, style: StrokeStyle(lineWidth: line, lineJoin: .round))
            }
            let head = Path(ellipseIn: CGRect(x: 0.2 * side, y: 0.34 * side, width: 0.6 * side, height: 0.5 * side))
            context.fill(head, with: .color(fur.coat))
            context.stroke(head, with: outline, lineWidth: line)
            // The head's outline stops where the ears begin.
            var crown = Path()
            crown.move(to: point(0.27, 0.46))
            crown.addLine(to: point(0.3, 0.36))
            crown.addLine(to: point(0.7, 0.36))
            crown.addLine(to: point(0.73, 0.46))
            crown.closeSubpath()
            context.fill(crown, with: .color(fur.coat))
            for eye in [0.38, 0.62] {
                context.fill(Path(ellipseIn: CGRect(x: (eye - 0.03) * side, y: 0.535 * side, width: 0.06 * side, height: 0.075 * side)),
                             with: .color(fur.face))
            }
            var nose = Path()
            nose.move(to: point(0.47, 0.655))
            nose.addLine(to: point(0.53, 0.655))
            nose.addLine(to: point(0.5, 0.69))
            nose.closeSubpath()
            context.fill(nose, with: .color(fur.face))
            var mouth = Path()
            mouth.move(to: point(0.44, 0.735))
            mouth.addQuadCurve(to: point(0.5, 0.69), control: point(0.49, 0.75))
            mouth.addQuadCurve(to: point(0.56, 0.735), control: point(0.51, 0.75))
            context.stroke(mouth, with: .color(fur.face), style: StrokeStyle(lineWidth: max(side * 0.022, 0.75), lineCap: .round))
        }
        .frame(width: size.points, height: size.points)
        .overlay(alignment: .bottomTrailing) {
            if online {
                let dot = max(size.points * 0.3, SenkoSpace.s8)
                Circle().fill(SenkoColor.success)
                    .overlay(Circle().strokeBorder(SenkoColor.paper, lineWidth: SenkoSpace.s2))
                    .frame(width: dot, height: dot)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(SenkoMotion.animation(.quick), value: online)
        .accessibilityHidden(true)
    }
}
