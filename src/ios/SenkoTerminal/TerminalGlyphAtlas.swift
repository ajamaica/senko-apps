import CoreText
import Metal
import UIKit

/// Slot allocation only; no GPU.
///
/// The texture is a grid of cell-sized slots filled row by row. A wide glyph
/// takes two slots side by side in one row. Slot 0 stays empty.
struct TerminalAtlasLayout {
    private let cellWidth: Int
    private let cellHeight: Int
    private let columns: Int
    private let rows: Int
    private var next = 1

    /// `side`, `cellWidth` and `cellHeight` are in pixels.
    init(side: Int, cellWidth: Int, cellHeight: Int) {
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        columns = side / cellWidth
        rows = side / cellHeight
    }

    /// The pixel origin of the next free slot for `span` cells (1 or 2); nil
    /// when full.
    mutating func allocate(span: Int) -> (x: Int, y: Int)? {
        guard span <= columns else { return nil }
        var slot = next
        if slot % columns + span > columns { slot += columns - slot % columns }
        guard slot / columns < rows else { return nil }
        next = slot + span
        return (slot % columns * cellWidth, slot / columns * cellHeight)
    }

    mutating func reset() {
        next = 1
    }
}

/// Glyphs drawn once by Core Text into one texture, for the grid renderer.
///
/// When the texture is full every slot is forgotten and `generation` goes up:
/// slots handed out before that must not be drawn again.
final class TerminalGlyphAtlas {
    static let side = 2048

    /// `.bgra8Unorm`, premultiplied.
    let texture: MTLTexture
    /// The size of one cell in pixels at `scale`.
    let cellWidth: Int, cellHeight: Int
    let scale: CGFloat
    private(set) var generation = 0

    private let metrics: TerminalCellMetrics
    private var layout: TerminalAtlasLayout
    /// By face, then ASCII value.
    private var ascii = emptyASCII
    /// Every other character, by face and scalar value.
    private var others = emptyOthers

    private static var emptyASCII: [[TerminalAtlasSlot?]] {
        Array(repeating: Array(repeating: nil, count: 128), count: 4)
    }

    private static var emptyOthers: [[UInt32: TerminalAtlasSlot]] {
        Array(repeating: [:], count: 4)
    }

    /// `side` is the texture's side in pixels.
    init?(device: MTLDevice, metrics: TerminalCellMetrics = .shared, scale: CGFloat,
          side: Int = TerminalGlyphAtlas.side) {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        self.texture = texture
        self.metrics = metrics
        self.scale = scale
        (cellWidth, cellHeight) = Self.cellPixels(metrics: metrics, scale: scale)
        layout = TerminalAtlasLayout(side: side, cellWidth: cellWidth, cellHeight: cellHeight)
    }

    /// The slot holding `scalar` in `face` (0 regular, 1 bold, 2 italic,
    /// 3 bold italic), `width` columns wide; drawn on first use. A cell holds
    /// one scalar, so that is what a glyph is looked up by.
    func slot(for scalar: Unicode.Scalar, face: Int, width: Int) -> TerminalAtlasSlot {
        let value = scalar.value
        if value < 128 {
            if let cached = ascii[face][Int(value)] { return cached }
            let made = add(Character(scalar), face: face, width: width)
            ascii[face][Int(value)] = made
            return made
        }
        if let cached = others[face][value] { return cached }
        let made = add(Character(scalar), face: face, width: width)
        others[face][value] = made
        return made
    }

    /// Glyph pixels as drawn (BGRA), rows top to bottom.
    static func rasterise(_ character: Character, face: Int, span: Int,
                          metrics: TerminalCellMetrics, scale: CGFloat) -> [UInt8] {
        draw(character, face: face, span: span, metrics: metrics, scale: scale).pixels
    }

    /// `rasterise`, and whether the font Core Text picked draws in its own
    /// colours. Text-style emoji fall back to such a font too.
    private static func draw(_ character: Character, face: Int, span: Int, metrics: TerminalCellMetrics,
                             scale: CGFloat) -> (pixels: [UInt8], isColour: Bool) {
        let cell = cellPixels(metrics: metrics, scale: scale)
        let pixelsWide = span * cell.width
        var pixels = [UInt8](repeating: 0, count: pixelsWide * cell.height * 4)
        let font = metrics.font(bold: face & 1 != 0, italic: face & 2 != 0)
        let text = NSAttributedString(string: String(character), attributes: [
            .font: font,
            // style: exception (Markdown and code: the glyph mask the terminal shader tints with the cell colour)
            .foregroundColor: UIColor.white,
        ])
        let line = CTLineCreateWithAttributedString(text)
        pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress, width: pixelsWide, height: cell.height, bitsPerComponent: 8,
                bytesPerRow: pixelsWide * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return }
            context.scaleBy(x: scale, y: scale)
            let lineHeight = font.ascender - font.descender + font.leading
            context.textPosition = CGPoint(x: 0, y: -font.descender + (metrics.cellHeight - lineHeight) / 2)
            CTLineDraw(line, context)
        }
        return (pixels, usesColourFont(line))
    }

    private static func usesColourFont(_ line: CTLine) -> Bool {
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        return runs.contains { run in
            let attributes = CTRunGetAttributes(run) as? [NSAttributedString.Key: Any]
            guard let font = attributes?[.font] as? UIFont else { return false }
            return CTFontGetSymbolicTraits(font as CTFont).contains(.traitColorGlyphs)
        }
    }

    private static func cellPixels(metrics: TerminalCellMetrics, scale: CGFloat) -> (width: Int, height: Int) {
        (Int((metrics.cellWidth * scale).rounded()), Int((metrics.cellHeight * scale).rounded()))
    }

    /// Draws `character` into a new slot, starting over when the texture is full.
    private func add(_ character: Character, face: Int, width: Int) -> TerminalAtlasSlot {
        let span = max(1, min(width, 2))
        var origin = layout.allocate(span: span)
        if origin == nil {
            startOver()
            origin = layout.allocate(span: span)
        }
        guard let origin else { return .blank }

        let (pixels, isColour) = Self.draw(character, face: face, span: span, metrics: metrics, scale: scale)
        let pixelsWide = span * cellWidth
        pixels.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            texture.replace(region: MTLRegionMake2D(origin.x, origin.y, pixelsWide, cellHeight),
                            mipmapLevel: 0, withBytes: base, bytesPerRow: pixelsWide * 4)
        }
        return TerminalAtlasSlot(x: UInt16(origin.x), y: UInt16(origin.y), isColour: isColour)
    }

    private func startOver() {
        ascii = Self.emptyASCII
        others = Self.emptyOthers
        layout.reset()
        generation += 1
    }
}
