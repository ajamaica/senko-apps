import SwiftUI

/// How long the check takes to draw or leave, and how long it waits first (milliseconds).
struct SenkoCheckDraw: Equatable {
    var duration: Int
    var delay: Int
}

extension SenkoMotion {
    /// Arriving, the check draws after the row has answered the tap; leaving, it goes at once. Reduce Motion
    /// shows the finished state.
    static func checkDraw(isOn: Bool, reduceMotion: Bool) -> SenkoCheckDraw {
        func milliseconds(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
        if reduceMotion { return SenkoCheckDraw(duration: 0, delay: 0) }
        return isOn
            ? SenkoCheckDraw(duration: milliseconds(standard), delay: milliseconds(quick))
            : SenkoCheckDraw(duration: milliseconds(quick), delay: 0)
    }
}

/// A check mark as one stroke, from the short arm to the long one. It reads the same in right-to-left.
struct SenkoCheckShape: Shape {
    /// The stroke's three points, as fractions of the rect.
    static let points: [CGPoint] = [CGPoint(x: 0.21, y: 0.52), CGPoint(x: 0.40, y: 0.71), CGPoint(x: 0.79, y: 0.31)]

    var layoutDirectionBehavior: LayoutDirectionBehavior { .fixed }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addLines(Self.points.map {
            CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height)
        })
        return path
    }
}

/// A check mark that draws itself when `isOn` turns true. It is decoration: the row that holds it states the
/// selection, so it is hidden from accessibility.
struct SenkoDrawnCheck: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let isOn: Bool
    private let size: CGFloat
    private let color: Color

    init(isOn: Bool, size: CGFloat = SenkoIconSize.control, color: Color = SenkoColor.ember) {
        self.isOn = isOn
        self.size = size
        self.color = color
    }

    var body: some View {
        let draw = SenkoMotion.checkDraw(isOn: isOn, reduceMotion: reduceMotion)
        SenkoCheckShape()
            .trim(from: 0, to: isOn ? 1 : 0)
            .stroke(color, style: StrokeStyle(lineWidth: size / 9, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .animation(reduceMotion ? nil : SenkoMotion.ease(Double(draw.duration) / 1000)
                .delay(Double(draw.delay) / 1000), value: isOn)
            .accessibilityHidden(true)
    }
}
