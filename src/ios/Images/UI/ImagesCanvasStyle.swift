import SwiftUI

/// The canvas's own look: the pasteboard around the document and the checkerboard under transparent pixels are the
/// editor's only colours outside `SenkoColor`. Mirrors src/shared/images/ui/canvas-colors.json (Android reads the same
/// file); ImagesChromeTests keeps the two equal.
enum ImagesCanvasStyle {
    /// Light then dark, as `#RRGGBB`.
    static let hex: [String: [String]] = [
        "pasteboard": ["#E4DCCB", "#171512"],
        "checkerA": ["#FFFFFF", "#3A3630"],
        "checkerB": ["#E9E4DA", "#2F2B26"],
    ]
    static let pasteboard = color("pasteboard")
    static let checkerA = color("checkerA")
    static let checkerB = color("checkerB")
    /// Checkerboard squares in screen points on the canvas (the same at every zoom), and in layer-row thumbnails.
    static let square: CGFloat = 8
    static let thumbnailSquare: CGFloat = 4
    /// The document's drop shadow on the pasteboard.
    static let shadowOpacity = 0.35
    static let shadowRadius: CGFloat = 12
    static let shadowY: CGFloat = 4

    private static func color(_ key: String) -> Color {
        let pair = hex[key] ?? []
        func value(_ index: Int) -> UInt32 { pair.indices.contains(index) ? UInt32(pair[index].dropFirst(), radix: 16) ?? 0 : 0 }
        return SenkoColor.dynamic(value(0), value(1))
    }
}

/// Whether the canvas shows the Add slot: a blank image is one layer with History empty (nothing to undo or redo) whose
/// picture is one flat colour or fully transparent. A photo just opened is also one layer with History empty; the flat
/// picture test keeps the slot off it.
enum ImagesBlankRule {
    static func isBlank(layerCount: Int, canUndo: Bool, canRedo: Bool, uniform: Bool) -> Bool {
        layerCount == 1 && !canUndo && !canRedo && uniform
    }

    /// The slot's width on a document of `document` points on screen: 300 at most, 12 pt inside each side; nil (no slot)
    /// when the document is too small to hold it (narrower than 144 or lower than 96 pt, as zoomed far out).
    static func slotWidth(document: CGSize) -> CGFloat? {
        guard document.width >= 144, document.height >= 96 else { return nil }
        return min(300, document.width - 24)
    }

    /// The slot takes touches only with no canvas tool open (none, or a panel-only tool); with Move, Select, Crop,
    /// Brush, Erase, Text or Paths open it is drawn but the canvas gets the touch.
    static func slotTakesTouches(tool: ImagesTool.Inspector?) -> Bool {
        guard let tool else { return true }
        return [.adjustments, .effects, .layers, .channels, .commands, .image].contains(tool)
    }

    /// Samples a 16 x 16 grid (x = i*w/16, y = j*h/16, integer division) of an RGBA buffer and compares each to the
    /// first sample. Fully transparent pixels match each other whatever their RGB.
    static func isUniform(rgba: Data, width: Int, height: Int) -> Bool {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return false }
        return rgba.withUnsafeBytes { raw -> Bool in
            let bytes = raw.bindMemory(to: UInt8.self)
            func pixel(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8, UInt8) {
                let at = (y * width + x) * 4
                return (bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3])
            }
            let first = pixel(0, 0)
            for j in 0..<16 {
                for i in 0..<16 {
                    let sample = pixel(i * width / 16, j * height / 16)
                    if sample.3 == 0 && first.3 == 0 { continue }
                    if sample != first { return false }
                }
            }
            return true
        }
    }
}

/// The dashed ember slot centred on a blank document. It is only drawn: the canvas's touch surface owns every touch on it
/// and opens the Add menu (`ImagesAddMenu`) for a tap inside it, so a pinch, a pan, a double tap or a long press starting
/// on it does what it does on the bare canvas. VoiceOver activates it through `open`. `compact` drops the second line
/// (a document narrower than 220 pt, or lower than 140 pt, on screen).
struct ImagesBlankSlot: View {
    let compact: Bool
    let open: () -> Void
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous)
        VStack(spacing: SenkoSpace.s6) {
            Image(systemName: "plus").senkoIcon(SenkoIconSize.large, weight: .semibold).foregroundStyle(SenkoColor.ember)
                .accessibilityHidden(true)
            Text("Add a photo").senkoType(.body, emphasis: true)
                .foregroundStyle(SenkoColor.ink)
            if !compact {
                Text("From Photos or Files, or start drawing").senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary)
            }
        }
        .multilineTextAlignment(.center).lineLimit(2).senkoFit(.moderate)
        .padding(.horizontal, SenkoSpace.s12).padding(.vertical, compact ? SenkoSpace.s10 : SenkoSpace.s16)
        .frame(maxWidth: .infinity, minHeight: 44)
        // The slot sits on the document's own pixels, whatever their colour: a surface under it keeps the words legible.
        .background { shape.fill(SenkoColor.surface.opacity(0.94)).overlay { shape.fill(SenkoColor.ember.opacity(SenkoOpacity.toneFill)) } }
        .overlay { shape.strokeBorder(SenkoColor.ember, style: StrokeStyle(lineWidth: SenkoBorder.strong, dash: [6, 4])) }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Add a photo"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .accessibilityIdentifier("images.canvas.addSlot")
    }
}

/// What lies under the document's pixels, in view points: its 1 device-pixel edge (`SenkoColor.line`) and drop shadow
/// just outside it, and the checkerboard (squares a constant `ImagesCanvasStyle.square` on screen, anchored to the
/// document's corner) inside it. Only the part near the viewport is drawn: zoomed in, the document can be thousands of
/// points across.
struct ImagesDocumentBacking: View {
    /// The document's pixels on screen, and the canvas area.
    let document: CGRect
    let viewport: CGRect
    @Environment(\.displayScale) private var displayScale
    var body: some View {
        let pixel = 1 / max(1, displayScale)
        let margin = ImagesCanvasStyle.shadowRadius * 3 + ImagesCanvasStyle.shadowY
        let edge = document.insetBy(dx: -pixel, dy: -pixel).intersection(viewport.insetBy(dx: -margin, dy: -margin))
        let inside = document.intersection(viewport)
        ZStack(alignment: .topLeading) {
            if !edge.isNull, !edge.isEmpty {
                Rectangle().fill(SenkoColor.line)
                    // style: exception (Document and canvas content: the document's drop shadow on the canvas)
                    .shadow(color: .black.opacity(ImagesCanvasStyle.shadowOpacity), radius: ImagesCanvasStyle.shadowRadius,
                            y: ImagesCanvasStyle.shadowY)
                    .frame(width: edge.width, height: edge.height)
                    .position(x: edge.midX, y: edge.midY)
            }
            if !inside.isNull, !inside.isEmpty {
                ImagesCheckerboard(phase: CGPoint(x: inside.minX - document.minX, y: inside.minY - document.minY))
                    .frame(width: inside.width, height: inside.height)
                    .position(x: inside.midX, y: inside.midY)
            }
        }
        .frame(width: viewport.width, height: viewport.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
