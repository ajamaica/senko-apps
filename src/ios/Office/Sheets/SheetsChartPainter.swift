import CoreGraphics
import CoreText
import Foundation
import UIKit

/// Draws an `SS_CHART_RENDER` display list with Core Graphics, by the contract's drawing rules
/// (src/shared/core/include/senko_sheets.h, SS_CHART_RENDER; Android: charts/ChartPainter.kt):
/// - butt caps, miter joins (limit 10), the nonzero fill rule;
/// - a shape's fill, then its stroke centred on the outline;
/// - a dashed line is 4 points on and 3 off whatever its width, starting at its first point;
/// - clips replace each other;
/// - arcs from angle a0 to a1 in radians, 0 at 12 o'clock, clockwise; a line joins the current point
///   to an arc's start;
/// - text always in the system sans (SF) at the run's size and weight (400 or 700), never the
///   workbook's family. It is measured and drawn at its real size (the context is scaled, never the
///   font: review R5e, I3), placed in its box [left, left + width] by `textAnchor`, then turned by
///   `rotation` degrees clockwise about (x, y). A real run wider than `width` is scaled down
///   horizontally to fit, to 80% at most; still too wide, it keeps 80% and is cut, ellipsis
///   included, to the box.
///
/// Thread-safe (no shared state): `image` runs off the main thread, so a chart's picture is made
/// once per display list and scale, and scrolling only moves layers (review R5e, I4).
enum SheetChartPainter {
    /// The least horizontal scale a run is squeezed to before it is cut.
    static let minimumTextScale: CGFloat = 0.8

    /// The display list as an image at `scale` pixels per point (opaque where the chart draws).
    static func image(_ display: SheetChartDisplay, scale: CGFloat, shortened: String?) -> CGImage? {
        let width = max(1, Int((display.width * scale).rounded(.up)))
        let height = max(1, Int((display.height * scale).rounded(.up)))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // Points, y down, from the chart's top-left.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        draw(display, in: context, shortened: shortened)
        return context.makeImage()
    }

    /// Draws `display` in `context`, whose user space is points, y down, the chart's top-left at 0, 0.
    static func draw(_ display: SheetChartDisplay, in context: CGContext, shortened: String?) {
        context.saveGState()
        context.setLineCap(.butt)
        context.setLineJoin(.miter)
        context.setMiterLimit(10)
        var clipped = false
        for item in display.items {
            switch item {
            case let .clip(x, y, w, h):
                // Clips replace each other: back to the state before any clip, then the new one.
                if clipped { context.restoreGState() }
                context.saveGState()
                context.clip(to: CGRect(x: x, y: y, width: w, height: h))
                clipped = true
            case let .rect(x, y, w, h, fill, stroke, radius):
                let rect = CGRect(x: x, y: y, width: w, height: h)
                let path = radius > 0 ? CGPath(roundedRect: rect, cornerWidth: min(radius, w / 2), cornerHeight: min(radius, h / 2), transform: nil)
                    : CGPath(rect: rect, transform: nil)
                shape(path, fill: fill, stroke: stroke, in: context)
            case let .line(points, color, width, dash):
                guard points.count >= 2 else { continue }
                let path = CGMutablePath()
                path.move(to: CGPoint(x: points[0].0, y: points[0].1))
                for point in points.dropFirst() { path.addLine(to: CGPoint(x: point.0, y: point.1)) }
                context.addPath(path)
                context.setStrokeColor(cgColor(color))
                context.setLineWidth(width)
                // 4 on, 3 off in points whatever the width, the phase starting at the first point.
                if dash { context.setLineDash(phase: 0, lengths: [4, 3]) }
                context.strokePath()
                if dash { context.setLineDash(phase: 0, lengths: []) }
            case let .path(steps, fill, stroke):
                shape(path(steps), fill: fill, stroke: stroke, in: context)
            case let .text(text):
                draw(text, in: context)
            }
        }
        if clipped { context.restoreGState() }
        context.restoreGState()
        if let shortened { note(shortened, display: display, in: context) }
    }

    /// A shape: its fill (nonzero), then its stroke centred on the outline.
    private static func shape(_ path: CGPath, fill: SheetChartDisplay.Color?, stroke: SheetChartDisplay.Stroke?, in context: CGContext) {
        if let fill {
            context.addPath(path)
            context.setFillColor(cgColor(fill))
            context.fillPath(using: .winding)
        }
        if let stroke {
            context.addPath(path)
            context.setStrokeColor(cgColor(stroke.color))
            context.setLineWidth(stroke.width)
            context.strokePath()
        }
    }

    /// A closed shape's steps as a path. The contract's arc angle `a` is the point
    /// (cx + r sin a, cy - r cos a): Core Graphics' angle `a - π/2` in this y-down space, increasing
    /// the same way.
    static func path(_ steps: [SheetChartDisplay.Step]) -> CGPath {
        let path = CGMutablePath()
        for step in steps {
            switch step {
            case let .move(x, y): path.move(to: CGPoint(x: x, y: y))
            case let .line(x, y):
                if path.isEmpty { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
            case let .arc(cx, cy, r, a0, a1):
                // `addArc` joins the current point to the arc's start with a line, as the contract says.
                path.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: a0 - .pi / 2, endAngle: a1 - .pi / 2,
                            clockwise: a1 < a0)
            case .close: path.closeSubpath()
            }
        }
        return path
    }

    static func cgColor(_ color: SheetChartDisplay.Color) -> CGColor {
        CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }

    /// The system sans at `size` and weight 400 or 700; `condensed` is SF's condensed width (still the
    /// system sans), for a run the regular width can't fit even at 80%.
    static func font(size: Double, bold: Bool, condensed: Bool = false) -> CTFont {
        // style: exception (Document and canvas content: a chart's labels drawn in the chart picture at the chart's own sizes)
        UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular, width: condensed ? .condensed : .standard) as CTFont
    }

    /// How a run is laid out in its box: the line to draw (cut when it had to be), its horizontal
    /// scale, its drawn width, and where it starts.
    struct TextFit {
        var line: CTLine
        var scale: CGFloat
        var drawnWidth: CGFloat
        var x: CGFloat
        var truncated: Bool
        /// Drawn in SF's condensed width.
        var condensed: Bool
    }

    /// The contract's text rule for one run, measured with Core Text at the run's real size.
    static func fit(_ text: SheetChartDisplay.Text) -> TextFit {
        func measured(condensed: Bool) -> (CTLine, CGFloat, [CFString: Any]) {
            let attributes: [CFString: Any] = [kCTFontAttributeName: font(size: text.size, bold: text.bold, condensed: condensed),
                                               kCTForegroundColorAttributeName: cgColor(text.color)]
            let made = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text.text as CFString, attributes as CFDictionary)!)
            return (made, CGFloat(CTLineGetTypographicBounds(made, nil, nil, nil)), attributes)
        }
        let box = CGFloat(text.width)
        var (line, real, attributes) = measured(condensed: false)
        // SF is wider than the engine's measure in places ("0%" at 9 pt is 14.3 pt against a 10.2 pt box):
        // a run the regular width can't fit even at 80% is drawn in SF's condensed width (still the
        // system sans), so short axis labels are scaled, not cut to "…".
        var condensed = false
        if box > 0, real * minimumTextScale > box + 0.01 {
            (line, real, attributes) = measured(condensed: true)
            condensed = true
        }
        var scale: CGFloat = 1
        var truncated = false
        if box > 0, real > box + 0.01 {
            scale = max(minimumTextScale, box / real)
            if real * scale > box + 0.01 {
                // Still too wide at 80%: cut it, ellipsis included, to the box at that scale.
                let ellipsis = CFAttributedStringCreate(nil, "\u{2026}" as CFString, attributes as CFDictionary)!
                let token = CTLineCreateWithAttributedString(ellipsis)
                if let cut = CTLineCreateTruncatedLine(line, Double(box / scale), .end, token) {
                    line = cut
                    truncated = true
                }
            }
        }
        let drawn = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) * scale
        let width = box > 0 ? box : drawn
        let left = CGFloat(text.left)
        let x: CGFloat = switch text.anchor {
        case .start: left
        case .middle: left + width / 2 - drawn / 2
        case .end: left + width - drawn
        }
        return TextFit(line: line, scale: scale, drawnWidth: drawn, x: x, truncated: truncated, condensed: condensed)
    }

    private static func draw(_ text: SheetChartDisplay.Text, in context: CGContext) {
        guard !text.text.isEmpty else { return }
        let fit = fit(text)
        context.saveGState()
        if text.rotation != 0 {
            // Clockwise in this y-down space; -90 reads upward.
            context.translateBy(x: text.x, y: text.y)
            context.rotate(by: text.rotation * .pi / 180)
            context.translateBy(x: -text.x, y: -text.y)
        }
        context.translateBy(x: fit.x, y: text.baseline)
        // Glyphs are drawn y up: flip back, and squeeze horizontally when the run had to fit.
        context.scaleBy(x: fit.scale, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(fit.line, context)
        context.restoreGState()
    }

    /// "Data shortened": a small note at the chart's bottom-right, on a translucent band.
    private static func note(_ label: String, display: SheetChartDisplay, in context: CGContext) {
        let attributes: [CFString: Any] = [kCTFontAttributeName: font(size: 8, bold: false),
                                           kCTForegroundColorAttributeName: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)]
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, label as CFString, attributes as CFDictionary)!)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) + 8
        let height: CGFloat = 12
        let x = max(0, CGFloat(display.width) - width - 4), y = max(0, CGFloat(display.height) - height - 4)
        context.saveGState()
        context.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: 3, cornerHeight: 3, transform: nil))
        context.setFillColor(CGColor(srgbRed: 0.25, green: 0.25, blue: 0.25, alpha: 0.8))
        context.fillPath()
        context.translateBy(x: x + 4, y: y + 9)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }

    /// A chart Senko can't draw (surface and map charts): a framed box with its name and why.
    static func placeholderImage(title: String, message: String, width: Double, height: Double, scale: CGFloat, dark: Bool) -> CGImage? {
        let ink = dark ? SheetChartDisplay.Color(red: 0.92, green: 0.9, blue: 0.87) : SheetChartDisplay.Color(red: 0.35, green: 0.35, blue: 0.35)
        let fill = dark ? SheetChartDisplay.Color(red: 0.13, green: 0.13, blue: 0.14) : SheetChartDisplay.Color(red: 1, green: 1, blue: 1)
        let line = SheetChartDisplay.Color(red: 0.75, green: 0.75, blue: 0.75)
        var items: [SheetChartDisplay.Item] = [
            .clip(x: 0, y: 0, w: width, h: height),
            .rect(x: 0, y: 0, w: width, h: height, fill: fill, stroke: .init(color: line, width: 1), radius: 0),
        ]
        let middle = height / 2
        items.append(.text(.init(role: "title", x: width / 2, y: middle - 14, text: title, size: 14, bold: true, color: ink, rotation: 0,
                                 left: 8, width: max(1, width - 16), baseline: middle - 4, anchor: .middle)))
        items.append(.text(.init(role: "chart", x: width / 2, y: middle + 6, text: message, size: 11, bold: false, color: ink, rotation: 0,
                                 left: 8, width: max(1, width - 16), baseline: middle + 14, anchor: .middle)))
        let display = SheetChartDisplay(chart: 0, kind: SheetChart.unsupportedKind, width: width, height: height, items: items,
                                        truncated: false, capped: [])
        return image(display, scale: scale, shortened: nil)
    }
}
