import SwiftUI

/// An icon's outline as the engine's `ui.icons` gives it: absolute M, L, Q, C and Z commands in a 24 × 24 box, drawn as
/// a round-capped, round-joined stroke. Pure; Android twin: SlideIconPath.kt.
enum SlideIconPath {
    enum Segment: Equatable {
        case move(CGPoint)
        case line(CGPoint)
        case quad(control: CGPoint, to: CGPoint)
        case curve(control1: CGPoint, control2: CGPoint, to: CGPoint)
        case close
    }

    /// The side of the box the paths are written in.
    static let box = 24.0

    /// `data`'s segments. Numbers are separated by spaces or commas; a command letter may touch its first number; more
    /// numbers than a command takes repeat it (after M, as lines). Anything that isn't a number or one of the five
    /// letters is skipped, and a command short of numbers draws nothing.
    static func parse(_ data: String) -> [Segment] {
        var segments: [Segment] = []
        var command: Character = "M"
        var numbers: [Double] = []
        func point(_ i: Int) -> CGPoint { CGPoint(x: numbers[i], y: numbers[i + 1]) }
        func flush() {
            let take: Int
            switch command {
            case "M", "L": take = 2
            case "Q": take = 4
            case "C": take = 6
            default: numbers.removeAll(); return
            }
            while numbers.count >= take {
                switch command {
                case "M": segments.append(.move(point(0))); command = "L"
                case "L": segments.append(.line(point(0)))
                case "Q": segments.append(.quad(control: point(0), to: point(2)))
                default: segments.append(.curve(control1: point(0), control2: point(2), to: point(4)))
                }
                numbers.removeFirst(take)
            }
            numbers.removeAll()
        }
        var number = ""
        func take() {
            if let value = Double(number), value.isFinite { numbers.append(value) }
            number = ""
        }
        for character in data {
            // A sign starts a number, except right after an exponent's "e".
            let exponent = number.last == "e" || number.last == "E"
            if character.isNumber || character == "." || ((character == "e" || character == "E") && !number.isEmpty && !exponent) {
                number.append(character)
            } else if character == "-" || character == "+" {
                if !exponent { take() }
                number.append(character)
            } else {
                take()
                guard character.isLetter else { continue }
                flush()
                command = Character(character.uppercased())
                if command == "Z" { segments.append(.close) }
            }
        }
        take()
        flush()
        return segments
    }

    /// The segments as a path fitted to `rect` (the 24-point box scaled to the smaller side and centred).
    static func path(_ segments: [Segment], in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / box
        let dx = rect.midX - box / 2 * scale, dy = rect.midY - box / 2 * scale
        func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale + dx, y: p.y * scale + dy) }
        var path = Path()
        for segment in segments {
            switch segment {
            case .move(let p): path.move(to: at(p))
            case .line(let p): path.addLine(to: at(p))
            case .quad(let control, let to): path.addQuadCurve(to: at(to), control: at(control))
            case .curve(let c1, let c2, let to): path.addCurve(to: at(to), control1: at(c1), control2: at(c2))
            case .close: path.closeSubpath()
            }
        }
        return path
    }

    /// The stroke's width in a tile whose box is `side` wide (the icon's own width in the 24-point box, scaled).
    static func lineWidth(_ stroke: Double, side: Double) -> Double { max(1, (stroke > 0 ? stroke : 2) * side / box) }
}

/// An icon drawn from its path, for the Icons gallery's tiles.
struct SlideIconShape: Shape {
    let segments: [SlideIconPath.Segment]

    func path(in rect: CGRect) -> Path { SlideIconPath.path(segments, in: rect) }
}
