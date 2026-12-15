import SwiftUI

/// A transform box handle. Photos draws all nine; Videos maps `VideoHandle` (corners + rotate) onto these 1:1. The order
/// of cases is the order the box draws them in (the rotate knob last).
enum EditorBoxHandle: String, CaseIterable, Hashable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, rotate
}

/// A snap guide in the box's coordinate space: a dashed line at x (vertical) or y (horizontal) running along `span`, or
/// across the whole view when `span` is nil.
enum EditorBoxGuide: Equatable, Sendable {
    case vertical(CGFloat, span: ClosedRange<CGFloat>? = nil)
    case horizontal(CGFloat, span: ClosedRange<CGFloat>? = nil)
}

/// The transform box Photos and Videos draw over a selected layer: dashed 1-pt ember snap guides, a 2-pt ember outline
/// through `corners` (clockwise from top-left; a rotated box is any quad), 12-pt paper handles with a 2-pt ember ring, the
/// filled ember rotate knob on a 1-pt stem from the top edge's midpoint, and an ember size chip centred 22 pt under the
/// lowest corner (or at `chipCenter` when the caller lays the chip out itself). A 1-pt paper halo runs under every ember
/// line and rings the knob, so the box reads on any picture (an ember outline vanishes on red). Everything is in the
/// coordinate space it is given (view points); it draws only, with no gestures and no hit testing, so the caller places
/// the handles (and their hit areas) itself.
struct EditorTransformBox: View {
    let corners: [CGPoint]
    let handles: [EditorBoxHandle: CGPoint]
    let guides: [EditorBoxGuide]
    let chip: String?
    let chipID: String
    var showsHandles = true
    /// Where the chip's centre goes; nil: `chipCenter(corners:)` (22 pt under the lowest corner).
    var chipCenter: CGPoint? = nil

    static let outlineWidth: CGFloat = 2
    static let handleDiameter: CGFloat = 12
    static let handleRing: CGFloat = 2
    static let stemWidth: CGFloat = 1
    static let guideWidth: CGFloat = 1
    static let guideDash: [CGFloat] = [4, 3]
    static let chipGap: CGFloat = 22
    /// The paper halo under the ember lines: 1 pt each side, at 80%.
    static let haloWidth: CGFloat = 1
    static let haloOpacity = 0.8
    static let knobRing: CGFloat = 1.5
    static let chipPadding = CGSize(width: 8, height: 4)
    /// The chip's text style (`chipFont` is its UIKit twin, for measuring).
    static let chipTextFont = SenkoType.micro.font().monospacedDigit()
    static var chipFont: UIFont { SenkoType.micro.uiFont(monospacedDigits: true) }
    /// The chip capsule's size for `text`.
    static func chipSize(_ text: String) -> CGSize {
        let size = (text as NSString).size(withAttributes: [.font: chipFont])
        return CGSize(width: ceil(size.width) + chipPadding.width * 2, height: ceil(size.height) + chipPadding.height * 2)
    }
    static var halo: Color { SenkoColor.paper.opacity(haloOpacity) }
    /// The size chip's text, "1920 × 1080 px", in the app's language (the kit's key, shared by Photos and Videos).
    static func sizeChip(width: Int, height: Int) -> String { AppLocalized("\(width) × \(height) px") }

    /// The chip's centre: 22 pt under the lowest corner, centred on the corners' horizontal extent.
    static func chipCenter(corners: [CGPoint]) -> CGPoint {
        guard let first = corners.first else { return .zero }
        let xs = corners.map(\.x)
        let bottom = corners.map(\.y).max() ?? first.y
        return CGPoint(x: ((xs.min() ?? first.x) + (xs.max() ?? first.x)) / 2, y: bottom + chipGap)
    }

    var body: some View {
        ZStack {
            Canvas { context, size in
                for guide in guides {
                    let line = Self.path(guide, in: size)
                    context.stroke(line, with: .color(Self.halo), lineWidth: Self.guideWidth + Self.haloWidth * 2)
                    context.stroke(line, with: .color(SenkoColor.ember), style: StrokeStyle(lineWidth: Self.guideWidth, dash: Self.guideDash))
                }
                guard corners.count == 4 else { return }
                var outline = Path()
                outline.addLines(corners)
                outline.closeSubpath()
                context.stroke(outline, with: .color(Self.halo), lineWidth: Self.outlineWidth + Self.haloWidth * 2)
                context.stroke(outline, with: .color(SenkoColor.ember), lineWidth: Self.outlineWidth)
                guard showsHandles else { return }
                if let knob = handles[.rotate] {
                    var stem = Path()
                    stem.move(to: CGPoint(x: (corners[0].x + corners[1].x) / 2, y: (corners[0].y + corners[1].y) / 2))
                    stem.addLine(to: knob)
                    context.stroke(stem, with: .color(Self.halo), lineWidth: Self.stemWidth + Self.haloWidth * 2)
                    context.stroke(stem, with: .color(SenkoColor.ember), lineWidth: Self.stemWidth)
                }
                let r = Self.handleDiameter / 2
                for handle in EditorBoxHandle.allCases {
                    guard let p = handles[handle] else { continue }
                    let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: Self.handleDiameter, height: Self.handleDiameter))
                    if handle == .rotate {
                        context.fill(dot, with: .color(SenkoColor.ember))
                        context.stroke(dot, with: .color(Self.halo), lineWidth: Self.knobRing)
                    } else {
                        context.fill(dot, with: .color(SenkoColor.paper))
                        context.stroke(dot, with: .color(SenkoColor.ember), lineWidth: Self.handleRing)
                    }
                }
            }
            .accessibilityHidden(true)
            if let chip, !corners.isEmpty {
                let centre = chipCenter ?? Self.chipCenter(corners: corners)
                Text(chip)
                    .font(Self.chipTextFont)
                    .foregroundStyle(SenkoColor.paper)
                    .padding(.horizontal, Self.chipPadding.width).padding(.vertical, Self.chipPadding.height)
                    .background(SenkoColor.ember, in: Capsule())
                    .fixedSize()
                    .position(centre)
                    .accessibilityIdentifier(chipID)
            }
        }
        .allowsHitTesting(false)
    }

    private static func path(_ guide: EditorBoxGuide, in size: CGSize) -> Path {
        var line = Path()
        switch guide {
        case let .vertical(x, span):
            let span = span ?? 0...size.height
            line.move(to: CGPoint(x: x, y: span.lowerBound))
            line.addLine(to: CGPoint(x: x, y: span.upperBound))
        case let .horizontal(y, span):
            let span = span ?? 0...size.width
            line.move(to: CGPoint(x: span.lowerBound, y: y))
            line.addLine(to: CGPoint(x: span.upperBound, y: y))
        }
        return line
    }
}
