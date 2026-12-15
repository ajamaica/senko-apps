import Foundation

/// The canvas's floating control (spec §5.1): Select · Draw ▾ · Zoom ▾. The tools map onto `DeckModel.touchTool`, whose
/// gesture ops are unchanged; Shape, Text and Pan are no longer tools (Insert draws shapes and text boxes, two fingers pan;
/// ruling 10). Pure; pinned by src/shared/decks/ui/canvas-cases.json. Android twin: decks/office/SlideCanvas.kt.
enum SlideCanvas {
    enum Tool: String, CaseIterable, Hashable {
        case select, pen, highlighter, eraser, scribble, freeform, curve

        /// `DeckModel.touchTool`'s value for the tool.
        var touchTool: String {
            switch self {
            case .select: "Select"
            case .pen: "Pen"
            case .highlighter: "Highlighter"
            case .eraser: "Eraser"
            case .scribble: "Scribble"
            case .freeform: "Freeform"
            case .curve: "Curve"
            }
        }

        var isDraw: Bool { self != .select }
        var id: String { self == .select ? "slides.canvas.tool.select" : "slides.canvas.tool.draw." + rawValue }
    }

    /// Draw ▾'s items, in order.
    static let drawTools: [Tool] = [.pen, .highlighter, .eraser, .scribble, .freeform, .curve]

    /// The control's tool for `DeckModel.touchTool`; anything else (the old Shape, Text and Pan chips) reads as Select.
    static func tool(touchTool: String) -> Tool { Tool.allCases.first { $0.touchTool == touchTool } ?? .select }

    /// The tool Draw's face shows: the current draw tool, else the last one used, else Pen.
    static func drawFace(current: Tool, last: Tool?) -> Tool {
        if current.isDraw { return current }
        if let last, last.isDraw { return last }
        return .pen
    }

    enum Zoom: String, CaseIterable {
        case fit, zoomIn = "in", zoomOut = "out"
        var id: String { "slides.canvas.tool.zoom." + rawValue }
    }

    static let minZoom = 0.1
    static let maxZoom = 4.0
    static let step = 1.25

    static func zoom(_ zoom: Zoom, from value: Double) -> Double {
        switch zoom {
        case .fit: 1
        case .zoomIn: min(maxZoom, value * step)
        case .zoomOut: max(minZoom, value / step)
        }
    }

    /// Zoom In stops at 400 %, Zoom Out at 10 %; Fit always works (it also re-centres a panned slide).
    static func canZoom(_ zoom: Zoom, from value: Double) -> Bool {
        switch zoom {
        case .fit: true
        case .zoomIn: value < maxZoom - 1e-9
        case .zoomOut: value > minZoom + 1e-9
        }
    }

    /// The smallest drawn size, in points, of a selection whose handles show (S4 critique #5).
    static let handlesMinimum: CGFloat = 16

    /// Whether a selected object's handles are drawn: not for a near-zero object (a picture still on its way in), whose 8
    /// handles would clump. `points` are the handles on screen; a line (one side 0) still shows them. Android twin:
    /// SlideCanvas.drawsHandles.
    static func drawsHandles(_ points: [CGPoint]) -> Bool {
        guard let first = points.first else { return true }
        var box = CGRect(origin: first, size: .zero)
        for point in points.dropFirst() { box = box.union(CGRect(origin: point, size: .zero)) }
        return max(box.width, box.height) >= handlesMinimum
    }

    /// A pinch's zoom from the zoom it started at, clamped.
    static func pinch(_ start: Double, scale: Double) -> Double { min(maxZoom, max(minZoom, start * scale)) }

    /// How far a pinch moves the slide so the point under the fingers stays put (S4 carry; ruling 16). `dx`, `dy` is that
    /// point from the slide box's centre when the pinch began; `to` is the clamped zoom (`pinch`), so past 400 % nothing
    /// drifts. Android twin: SlideCanvas.focalShift.
    static func focalShift(_ dx: Double, _ dy: Double, from: Double, to: Double) -> (dx: Double, dy: Double) {
        guard from > 0 else { return (0, 0) }
        let k = 1 - to / from
        return (dx * k, dy * k)
    }
}
