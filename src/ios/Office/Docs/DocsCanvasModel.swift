import CoreGraphics
import Foundation

// The WordCraft canvas's non-visual parts (D2b prototype; Android: DocsCanvasModel.kt): positions,
// the page view's geometry, which raster tiles an edit makes stale, IME marked text, UITextInput's
// offsets over WordCraft's positions, the ribbon's commands and selection rects. Tested by
// DocsCanvasModelTests without the engine (except the catalog check).

/// The story a position is in (WordCraft's `StoryRef`: `"body"` or `{"part": n}`).
enum DocsStory: Hashable, Comparable {
    case body
    case part(Int)

    static func < (a: DocsStory, b: DocsStory) -> Bool {
        switch (a, b) {
        case (.body, .part): true
        case let (.part(x), .part(y)): x < y
        default: false
        }
    }
}

/// A WordCraft position: `{"story","path","off"}`. `off` is a UTF-8 byte offset in the paragraph
/// at `path` (`[block]`, or `[block, row, cell, block]` in a table cell). Paths compare
/// lexicographically, which is document order.
struct DocsPos: Hashable, Comparable {
    var story: DocsStory = .body
    var path: [Int]
    var off: Int

    init(story: DocsStory = .body, path: [Int], off: Int) {
        (self.story, self.path, self.off) = (story, path, off)
    }

    init?(json: Any?) {
        guard let object = json as? [String: Any], let path = object["path"] as? [Int], let off = object["off"] as? Int else { return nil }
        switch object["story"] {
        case nil, "body" as String: story = .body
        case let part as [String: Any]:
            guard let index = part["part"] as? Int else { return nil }
            story = .part(index)
        default: return nil
        }
        (self.path, self.off) = (path, off)
    }

    var json: [String: Any] {
        let story: Any = switch self.story {
        case .body: "body"
        case .part(let index): ["part": index]
        }
        return ["story": story, "path": path, "off": off]
    }

    static func < (a: DocsPos, b: DocsPos) -> Bool {
        if a.story != b.story { return a.story < b.story }
        if a.path != b.path { return a.path.lexicographicallyPrecedes(b.path) }
        return a.off < b.off
    }
}

/// WordCraft's caret for a position (`WD_HIT`), in page points.
struct DocsCaret: Equatable {
    var page: Int
    var x: CGFloat
    var top: CGFloat
    var height: CGFloat

    init(page: Int, x: CGFloat, top: CGFloat, height: CGFloat) {
        (self.page, self.x, self.top, self.height) = (page, x, top, height)
    }

    init?(json: Any?) {
        guard let c = json as? [String: Any], let page = c["page"] as? Int, let x = (c["x"] as? NSNumber)?.doubleValue,
              let top = (c["top"] as? NSNumber)?.doubleValue, let height = (c["height"] as? NSNumber)?.doubleValue else { return nil }
        self.init(page: page, x: x, top: top, height: height)
    }

    var rect: CGRect { CGRect(x: x, y: top, width: 0, height: height) }
}

/// One raster tile: a strip of a page `DocsTileGrid.tileHeight` points tall, the page's full width or, zoomed in, one
/// of its `DocsTileGrid.columns`.
struct DocsTileKey: Hashable, Comparable {
    var page: Int
    var row: Int
    /// The column: 0 unless the page is drawn wider than one tile may be (pinch to zoom).
    var col = 0

    static func < (a: DocsTileKey, b: DocsTileKey) -> Bool { (a.page, a.row, a.col) < (b.page, b.row, b.col) }
}

/// How pages are cut into raster tiles at a pixel scale (pixels per page point): strips `tileHeight` points tall,
/// split into columns when a strip would be wider than `maxWidthPixels`, so no tile is more than
/// `maxWidthPixels` x `maxHeightPixels` (well under WordCraft's 4 Mpx raster limit) at any zoom. At the fit on a
/// phone it is one full-width strip per 256 points, as before pinch to zoom. Android: DocsTileGrid.
struct DocsTileGrid: Equatable {
    static let maxWidthPixels: CGFloat = 1280
    static let maxHeightPixels: CGFloat = 1024
    /// One pixel per point: 256-point full-width strips.
    static let standard = DocsTileGrid(pixelScale: 1)

    let pixelScale: CGFloat
    /// A strip's height in page points.
    let tileHeight: CGFloat

    init(pixelScale: CGFloat) {
        self.pixelScale = pixelScale
        tileHeight = max(16, min(DocsPageGeometry.tileHeight, (Self.maxHeightPixels / max(pixelScale, 0.01)).rounded(.down)))
    }

    /// How many columns a page `pageWidth` points wide is cut into.
    func columns(pageWidth: CGFloat) -> Int { max(1, Int((pageWidth * pixelScale / Self.maxWidthPixels).rounded(.up))) }
}

/// Docs 6's page view: pages one under another with gaps, each as wide as the window allows (less a
/// side margin), up to `maxZoom` on a wide window, centred.
struct DocsPageGeometry: Equatable {
    static let gap: CGFloat = 16
    static let margin: CGFloat = 12
    static let maxZoom: CGFloat = 1.4
    /// A tile's height in page points at most (a page is drawn as strips this tall; zoomed in, less: DocsTileGrid).
    static let tileHeight: CGFloat = 256

    /// Make Larger and Make Smaller, and pinch to zoom (DocsZoom): the user's scale on top of the fit.
    static let minUserScale: CGFloat = 0.5
    static let maxUserScale: CGFloat = 3
    static func clampedScale(_ scale: CGFloat) -> CGFloat { min(max(scale, minUserScale), maxUserScale) }

    let pages: [CGSize]
    let width: CGFloat
    let zoom: CGFloat
    /// The content's width: the window's, or wider when the user scale makes a page wider.
    let contentWidth: CGFloat
    private let tops: [CGFloat]

    init(pages: [CGSize], width: CGFloat, userScale: CGFloat = 1) {
        self.pages = pages
        self.width = width
        let widest = pages.map(\.width).max() ?? 612
        zoom = max(0.1, min(Self.maxZoom, (width - 2 * Self.margin) / widest)) * Self.clampedScale(userScale)
        contentWidth = max(width, widest * zoom + 2 * Self.margin)
        var y = Self.gap
        var tops: [CGFloat] = []
        for page in pages {
            tops.append(y)
            y += page.height * zoom + Self.gap
        }
        self.tops = tops
    }

    var contentHeight: CGFloat {
        guard let last = pages.indices.last else { return 0 }
        return frame(of: last).maxY + Self.gap
    }

    /// The page's frame in the view.
    func frame(of page: Int) -> CGRect {
        let size = pages[page]
        let w = size.width * zoom
        return CGRect(x: max(Self.margin, (width - w) / 2), y: tops[page], width: w, height: size.height * zoom)
    }

    /// A rect in page points to the view.
    func viewRect(_ rect: CGRect, page: Int) -> CGRect {
        let frame = frame(of: page)
        return CGRect(x: frame.minX + rect.minX * zoom, y: frame.minY + rect.minY * zoom, width: rect.width * zoom, height: rect.height * zoom)
    }

    /// The page under a view point (the nearest one in a gap), and the point in its points, clamped to it.
    func pagePoint(at point: CGPoint) -> (page: Int, point: CGPoint)? {
        guard let (page, at) = location(at: point) else { return nil }
        return (page, CGPoint(x: min(max(0, at.x), pages[page].width), y: min(max(0, at.y), pages[page].height)))
    }

    /// The page under a view point (the nearest one in a gap), and the point in its points, not clamped: off the
    /// page it is outside the page's size (pinch to zoom keeps it under the fingers wherever they are).
    func location(at point: CGPoint) -> (page: Int, point: CGPoint)? {
        guard !pages.isEmpty else { return nil }
        var page = 0
        for index in pages.indices where point.y >= tops[index] - Self.gap / 2 { page = index }
        let frame = frame(of: page)
        return (page, CGPoint(x: (point.x - frame.minX) / zoom, y: (point.y - frame.minY) / zoom))
    }

    /// A page point in the view.
    func viewPoint(_ point: CGPoint, page: Int) -> CGPoint {
        let frame = frame(of: page)
        return CGPoint(x: frame.minX + point.x * zoom, y: frame.minY + point.y * zoom)
    }

    func rows(of page: Int, grid: DocsTileGrid = .standard) -> Int { Int((pages[page].height / grid.tileHeight).rounded(.up)) }

    /// A tile's area in page points.
    func tileArea(_ key: DocsTileKey, grid: DocsTileGrid = .standard) -> CGRect {
        let size = pages[key.page]
        let top = CGFloat(key.row) * grid.tileHeight
        let width = size.width / CGFloat(grid.columns(pageWidth: size.width))
        return CGRect(x: CGFloat(key.col) * width, y: top, width: width, height: min(grid.tileHeight, size.height - top))
    }

    /// The tiles that intersect a view rect, in order.
    func tiles(in rect: CGRect, grid: DocsTileGrid = .standard) -> [DocsTileKey] {
        var keys: [DocsTileKey] = []
        for page in pages.indices {
            let frame = frame(of: page)
            guard frame.intersects(rect) else { continue }
            let columns = grid.columns(pageWidth: pages[page].width)
            for row in 0..<rows(of: page, grid: grid) {
                for col in 0..<columns {
                    let key = DocsTileKey(page: page, row: row, col: col)
                    if viewRect(tileArea(key, grid: grid), page: page).intersects(rect) { keys.append(key) }
                }
            }
        }
        return keys
    }
}

/// Pinch to zoom on the page view: its range over the fit, and the scroll that keeps the point under the fingers
/// where it is. Android: DocsZoom in DocsCanvasModel.kt.
enum DocsZoom {
    /// The fit to the window's width (a two-finger double tap goes back to it).
    static let fit: CGFloat = 1
    /// A pinch goes up to 3x the fit (Make Larger's limit too).
    static let maxScale: CGFloat = DocsPageGeometry.maxUserScale

    /// The user scale a pinch asks for, from the fit (or from where Make Smaller left it, when that is less) to 3x.
    static func pinched(_ scale: CGFloat, from start: CGFloat) -> CGFloat {
        min(max(scale, min(fit, start)), maxScale)
    }

    /// The content offset that shows `anchor` (a page and a point on it) at `screen` (a point of the window, from its
    /// top left), kept inside the content and its insets (the keyboard's).
    static func offset(keeping anchor: (page: Int, point: CGPoint), at screen: CGPoint, in geometry: DocsPageGeometry,
                       viewport: CGSize, top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) -> CGPoint {
        guard anchor.page < geometry.pages.count else { return .zero }
        let target = geometry.viewPoint(anchor.point, page: anchor.page)
        let maxX = max(-left, geometry.contentWidth - viewport.width + right)
        let maxY = max(-top, geometry.contentHeight - viewport.height + bottom)
        return CGPoint(x: min(max(target.x - screen.x, -left), maxX), y: min(max(target.y - screen.y, -top), maxY))
    }
}

/// The canvas with the editor's bars over it, edge to edge (Android: DocsViewport in DocsCanvasModel.kt): the scroll
/// view's size and its content insets. `top`: the chrome above the page (status bar, navigation bar, ribbon, title row,
/// find, the agent banner); `bottom`: below it (the Draft card, the keyboard with its bar, the home indicator); `left`
/// and `right`: on a wide window the gray gutter beside the page column (nothing covers those: the pages fit between
/// them at rest and pass over them zoomed in). Offsets are UIScrollView's: at rest (-left, -top).
struct DocsViewport: Equatable {
    var size: CGSize
    var top: CGFloat = 0
    var left: CGFloat = 0
    var bottom: CGFloat = 0
    var right: CGFloat = 0

    /// The width the pages fit to: the view's less the side insets (the page column).
    var fitWidth: CGFloat { max(0, size.width - left - right) }

    var minOffset: CGPoint { CGPoint(x: -left, y: -top) }
    func maxOffset(_ geometry: DocsPageGeometry) -> CGPoint {
        CGPoint(x: max(-left, geometry.contentWidth - size.width + right),
                y: max(-top, geometry.pages.isEmpty ? -top : geometry.contentHeight - size.height + bottom))
    }

    /// An offset kept within the limits (the content and the bars' insets).
    func clamp(_ offset: CGPoint, _ geometry: DocsPageGeometry) -> CGPoint {
        let high = maxOffset(geometry)
        return CGPoint(x: min(max(offset.x, -left), high.x), y: min(max(offset.y, -top), high.y))
    }

    /// The part of the view no bar covers, in the view's own coordinates (from its top left, not scrolled).
    var uncovered: CGRect { CGRect(x: 0, y: top, width: size.width, height: max(0, size.height - top - bottom)) }

    /// Whether `rect` (content coordinates) shows, at least in part, outside the bars at `offset`.
    func shows(_ rect: CGRect, at offset: CGPoint) -> Bool {
        rect.maxY > offset.y + top && rect.minY < offset.y + size.height - bottom
            && rect.maxX >= offset.x && rect.minX <= offset.x + size.width
    }

    /// The offset that shows `rect` (content coordinates; the caret) with `margin` around it between the bars, from
    /// `offset`: unchanged when it already shows; up or down and sideways only as far as needed.
    func reveal(_ rect: CGRect, from offset: CGPoint, margin: CGSize, _ geometry: DocsPageGeometry) -> CGPoint {
        var target = offset
        if rect.minY - margin.height < offset.y + top {
            target.y = rect.minY - margin.height - top
        } else if rect.maxY + margin.height > offset.y + size.height - bottom {
            target.y = rect.maxY + margin.height - size.height + bottom
        }
        if rect.minX - margin.width < offset.x {
            target.x = rect.minX - margin.width
        } else if rect.maxX + margin.width > offset.x + size.width {
            target.x = rect.maxX + margin.width - size.width
        }
        return clamp(target, geometry)
    }

    /// The offset after the bars change from `old` to these: the content keeps its place under the top chrome's edge
    /// (at rest it stays at rest), then is kept within the limits.
    func follow(_ old: DocsViewport, offset: CGPoint, _ geometry: DocsPageGeometry) -> CGPoint {
        let x = offset.x <= -old.left ? -left : offset.x
        return clamp(CGPoint(x: x, y: offset.y + old.top - top), geometry)
    }

    /// Zoomed in past the column: a one-finger drag pans freely, both ways at once (no directional lock), and bounces
    /// sideways. At the fit it scrolls up and down only, as before.
    func pansBothWays(_ geometry: DocsPageGeometry) -> Bool { geometry.contentWidth > fitWidth + 0.5 }
}

/// The raster tiles kept in memory: zoomed in, a long document's tiles add up, so past `maxPixels` the ones farthest
/// from what shows are dropped (drawn again when scrolled back to). Android: DocsTileCache.
enum DocsTileCache {
    /// 16 Mpx: 64 MB of RGBA, about ten phone pages at the fit.
    static let maxPixels = 16 * 1024 * 1024

    /// The tiles to drop: none within the budget; else the farthest from `visible` first, never one that shows.
    static func evicted(_ tiles: [(key: DocsTileKey, rect: CGRect, pixels: Int)], visible: CGRect,
                        maxPixels: Int = maxPixels) -> Set<DocsTileKey> {
        var total = tiles.reduce(0) { $0 + $1.pixels }
        guard total > maxPixels else { return [] }
        func distance(_ rect: CGRect) -> CGFloat {
            let dx = max(0, visible.minX - rect.maxX, rect.minX - visible.maxX)
            let dy = max(0, visible.minY - rect.maxY, rect.minY - visible.maxY)
            return hypot(dx, dy)
        }
        var dropped: Set<DocsTileKey> = []
        let candidates = tiles.filter { !$0.rect.intersects(visible) }.sorted { distance($0.rect) > distance($1.rect) }
        for tile in candidates where total > maxPixels {
            dropped.insert(tile.key)
            total -= tile.pixels
        }
        return dropped
    }
}

/// Which cached tiles an edit makes stale. WordCraft gives no damage region, so the rule is
/// conservative: from the edited line's top to the end of the document (text reflows onto later
/// pages), the page before too when the edit is near a page's top (lines can flow back), and any
/// page that no longer exists.
enum DocsTileInvalidation {
    /// An edit this close to a page's top (points) may pull lines back onto the page before.
    static let flowBack: CGFloat = 144

    /// `tileHeight`: the height (`DocsTileGrid.tileHeight`) of the grid the cached tiles were cut with.
    static func dropped(_ cached: Set<DocsTileKey>, editPage: Int, editTop: CGFloat, pageCount: Int,
                        tileHeight: CGFloat = DocsPageGeometry.tileHeight) -> Set<DocsTileKey> {
        cached.filter { key in
            if key.page >= pageCount || key.page > editPage { return true }
            if key.page == editPage { return CGFloat(key.row + 1) * tileHeight > editTop }
            return key.page == editPage - 1 && editTop < flowBack
        }
    }
}

/// IME marked text (Japanese, Chinese): kept on the host and drawn at the caret until the input
/// method commits it; a commit runs one `text.insert` (spec §7.3).
struct DocsMarkedText: Equatable {
    private(set) var text: String?
    private(set) var selected = NSRange(location: 0, length: 0)

    var isActive: Bool { text != nil }

    /// `setMarkedText`: empty text ends the composition with nothing to insert.
    mutating func set(_ marked: String, selected: NSRange) {
        if marked.isEmpty {
            text = nil
            self.selected = NSRange(location: 0, length: 0)
        } else {
            text = marked
            self.selected = selected
        }
    }

    /// `unmarkText`: the text to insert, if any.
    mutating func commit() -> String? {
        defer { text = nil }
        return text
    }

    /// `insertText` while composing replaces the marked text: the text to insert.
    mutating func insert(_ committed: String) -> String {
        text = nil
        return committed
    }

    /// `deleteBackward`: true when it edited the marked text (nothing reaches the document).
    mutating func deleteBackward() -> Bool {
        guard var marked = text else { return false }
        marked.removeLast()
        set(marked, selected: NSRange(location: (marked as NSString).length, length: 0))
        return true
    }
}

/// The body's top-level blocks (`WD_INSPECT`'s `document.blocks`) as one UTF-16 string, for
/// UITextInput's offsets: each paragraph's text then one separator; a table is one U+FFFC.
/// Positions inside a table map to the table. Only the body; headers and notes aren't indexed.
struct DocsTextIndex {
    private struct Block {
        var index: Int
        /// nil for a table.
        var text: String?
        var start: Int
        var length: Int
        /// A table's cells' text by row (WordCraft's `document.inspect`); empty for a paragraph.
        var cells: [[String]] = []
    }

    private let blocks: [Block]
    let length: Int

    /// The body paragraphs' texts, in order (tables left out): Document Info's counts on WordCraft.
    var paragraphTexts: [String] { blocks.compactMap(\.text) }

    /// The body has a table (a double tap may be on a column border).
    var hasTable: Bool { blocks.contains { $0.text == nil } }

    init(blocks json: [[String: Any]]) {
        var blocks: [Block] = []
        var start = 0
        for (fallback, block) in json.enumerated() {
            let index = block["index"] as? Int ?? fallback
            let text = block["type"] as? String == "paragraph" ? (block["text"] as? String ?? "") : nil
            let length = text.map { ($0 as NSString).length } ?? 1
            let cells = (block["cells"] as? [[Any]] ?? []).map { $0.map { $0 as? String ?? "" } }
            blocks.append(Block(index: index, text: text, start: start, length: length, cells: cells))
            start += length + 1
        }
        self.blocks = blocks
        length = max(0, start - 1)
    }

    var start: DocsPos { DocsPos(path: [blocks.first?.index ?? 0], off: 0) }
    var end: DocsPos { position(at: length) }

    func offset(of pos: DocsPos) -> Int {
        guard pos.story == .body, let top = pos.path.first,
              let block = blocks.first(where: { $0.index == top }) ?? blocks.last(where: { $0.index < top }) else { return 0 }
        guard let text = block.text, pos.path.count == 1, block.index == top else { return block.start }
        let utf8 = Array(text.utf8)
        let prefix = String(decoding: utf8.prefix(min(pos.off, utf8.count)), as: UTF8.self)
        return block.start + (prefix as NSString).length
    }

    func position(at offset: Int) -> DocsPos {
        guard let first = blocks.first else { return DocsPos(path: [0], off: 0) }
        let offset = min(max(0, offset), length)
        let block = blocks.last { $0.start <= offset } ?? first
        guard let text = block.text else { return DocsPos(path: [block.index], off: 0) }
        let units = min(offset - block.start, block.length)
        let prefix = (text as NSString).substring(to: units)
        return DocsPos(path: [block.index], off: prefix.utf8.count)
    }

    /// The body as the canvas's accessibility value (VoiceOver off, the UI tests): each paragraph's text on its line,
    /// a table's rows on theirs with a tab between cells (a cell's own paragraphs joined by a space).
    var spokenText: String {
        blocks.map { block in
            block.text ?? block.cells.map { $0.map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\t") }
                .joined(separator: "\n")
        }.joined(separator: "\n")
    }

    func text(from a: DocsPos, to b: DocsPos) -> String {
        let (x, y) = (offset(of: a), offset(of: b))
        let whole = blocks.map { $0.text ?? "\u{FFFC}" }.joined(separator: "\n") as NSString
        let lower = min(x, y, whole.length), upper = min(max(x, y), whole.length)
        return whole.substring(with: NSRange(location: lower, length: upper - lower))
    }
}

/// A list's kind as the chrome shows it (Bullets or Numbering).
enum DocsListKind: String, Equatable { case bullet, number }

/// The ribbon's and shortcuts' commands on WordCraft (only these work in the prototype; the rest
/// of the ribbon is present but disabled).
struct DocsWordCraftCommand {
    let id: String
    let params: [String: Any]
    /// It changes the document's text or formatting (so the canvas redraws from the paragraph it
    /// touched); undo, redo and selection commands are handled apart.
    var edits = true

    /// It can change the document: an edit, or undo and redo (Ask Senko's lock refuses these; R3: an undo below the
    /// message's history mark would make its squash inexact).
    var changesDocument: Bool { edits || id == "edit.undo" || id == "edit.redo" }

    /// The editor's commands (buttons, the ribbon, the keyboard bar, shortcuts) on WordCraft. nil for
    /// Find (the editor's find bar). Next and Previous Cell are WordCraft's Tab and Shift+Tab in a table: the next
    /// cell with its text selected (a new row after the last cell), the previous cell.
    static func `for`(_ command: OfficeCommand) -> DocsWordCraftCommand? {
        switch command {
        case .bold: DocsWordCraftCommand(id: "format.bold", params: [:])
        case .italic: DocsWordCraftCommand(id: "format.italic", params: [:])
        case .underline: DocsWordCraftCommand(id: "format.underline", params: [:])
        case .strikethrough: DocsWordCraftCommand(id: "format.strikethrough", params: [:])
        case .subscript: DocsWordCraftCommand(id: "format.subscript", params: [:])
        case .superscript: DocsWordCraftCommand(id: "format.superscript", params: [:])
        case .undo: DocsWordCraftCommand(id: "edit.undo", params: [:], edits: false)
        case .redo: DocsWordCraftCommand(id: "edit.redo", params: [:], edits: false)
        case .selectAll: DocsWordCraftCommand(id: "select.all", params: [:], edits: false)
        case .alignLeft: DocsWordCraftCommand(id: "para.alignLeft", params: [:])
        case .alignCenter: DocsWordCraftCommand(id: "para.alignCenter", params: [:])
        case .alignRight: DocsWordCraftCommand(id: "para.alignRight", params: [:])
        case .justify: DocsWordCraftCommand(id: "para.justify", params: [:])
        case .bullets: DocsWordCraftCommand(id: "para.bullets", params: [:])
        case .numbering: DocsWordCraftCommand(id: "para.numbering", params: [:])
        case .indent: DocsWordCraftCommand(id: "para.indent", params: [:])
        case .outdent: DocsWordCraftCommand(id: "para.outdent", params: [:])
        case .heading1: style("Heading 1")
        case .heading2: style("Heading 2")
        case .heading3: style("Heading 3")
        case .normal: style("Normal")
        case .nextCell: DocsWordCraftCommand(id: "text.tab", params: [:])
        case .previousCell: DocsWordCraftCommand(id: "text.backTab", params: [:], edits: false)
        case .find: nil
        }
    }

    /// A paragraph style by name or id (WordCraft's `para.style` takes either).
    static func style(_ name: String) -> DocsWordCraftCommand { DocsWordCraftCommand(id: "para.style", params: ["style": name]) }

    /// A font family; nil (the style's font) has no WordCraft command.
    static func font(_ family: String?) -> DocsWordCraftCommand? {
        family.map { DocsWordCraftCommand(id: "format.font", params: ["name": $0]) }
    }

    /// A size in OOXML half points; nil (the style's size) has no WordCraft command.
    static func size(halfPoints: Int?) -> DocsWordCraftCommand? {
        halfPoints.map { DocsWordCraftCommand(id: "format.size", params: ["size": Double($0) / 2]) }
    }

    /// A font colour (`RRGGBB`); nil is automatic.
    static func color(_ hex: String?) -> DocsWordCraftCommand {
        DocsWordCraftCommand(id: "format.color", params: ["color": hex ?? "auto"])
    }

    /// An OOXML highlight name (the editor's palette); nil removes the highlight.
    static func highlight(_ name: String?) -> DocsWordCraftCommand {
        let wordcraft: [String: String] = ["green": "brightGreen", "cyan": "turquoise", "magenta": "pink", "lightGray": "gray25",
                                           "darkGray": "gray50", "darkCyan": "teal", "darkMagenta": "violet"]
        return DocsWordCraftCommand(id: "format.highlight", params: ["color": name.map { wordcraft[$0] ?? $0 } ?? "none"])
    }

    static let clearFormatting = DocsWordCraftCommand(id: "format.clear", params: [:])
    static let pageBreak = DocsWordCraftCommand(id: "insert.pageBreak", params: [:])

    /// The editor's table commands (the ribbon's Table tab) on WordCraft's table at the caret.
    static func table(_ command: OfficeEditorModel.TableCommand) -> DocsWordCraftCommand {
        let id = switch command {
        case .insertRowAbove: "table.insertRowAbove"
        case .insertRowBelow: "table.insertRowBelow"
        case .insertColumnLeft: "table.insertColumnLeft"
        case .insertColumnRight: "table.insertColumnRight"
        case .deleteRow: "table.deleteRow"
        case .deleteColumn: "table.deleteColumn"
        case .deleteTable: "table.deleteTable"
        }
        return DocsWordCraftCommand(id: id, params: [:])
    }

    static func table(rows: Int, columns: Int) -> DocsWordCraftCommand {
        DocsWordCraftCommand(id: "insert.table", params: ["rows": rows, "cols": columns])
    }

    /// A picture from its bytes (never a path: Senko refuses those), `width` in points.
    static func picture(_ data: Data, width: Double, alt: String? = nil) -> DocsWordCraftCommand {
        var params: [String: Any] = ["data": data.base64EncodedString(), "width": width]
        if let alt { params["alt"] = alt }
        return DocsWordCraftCommand(id: "insert.picture", params: params)
    }

    var json: [String: Any] { ["id": id, "params": params] }
}

/// The selection highlight from WordCraft's carets at its two ends. `WD_HIT` has no selection
/// rects yet (WordCraft's `Layout::selection_rects` isn't exposed), so lines between the ends are
/// filled across the text column: the first line from its caret to the column's right, the last
/// from the column's left to its caret, and whole column bands between (to the bottom margin on
/// the first page, from the top margin on the last).
enum DocsSelectionRects {
    /// WordCraft's own rectangles (`WD_HIT` with anchor and focus): `{"rects":[{"page","x","y","width","height"}]}`.
    static func parse(_ json: Any?) -> [(page: Int, rect: CGRect)] {
        guard let rects = (json as? [String: Any])?["rects"] as? [[String: Any]] else { return [] }
        return rects.compactMap { r in
            guard let page = r["page"] as? Int, let x = (r["x"] as? NSNumber)?.doubleValue, let y = (r["y"] as? NSNumber)?.doubleValue,
                  let w = (r["width"] as? NSNumber)?.doubleValue, let h = (r["height"] as? NSNumber)?.doubleValue else { return nil }
            return (page, CGRect(x: x, y: y, width: w, height: h))
        }
    }

    static func rects(from a: DocsCaret, to b: DocsCaret, columns: (Int) -> ClosedRange<CGFloat>,
                      margins: (Int) -> (top: CGFloat, bottom: CGFloat) = { _ in (72, 720) }) -> [(page: Int, rect: CGRect)] {
        let (first, last) = (a.page, a.top) <= (b.page, b.top) ? (a, b) : (b, a)
        func band(_ page: Int, _ y0: CGFloat, _ y1: CGFloat) -> (page: Int, rect: CGRect)? {
            let column = columns(page)
            guard y1 > y0 else { return nil }
            return (page, CGRect(x: column.lowerBound, y: y0, width: column.upperBound - column.lowerBound, height: y1 - y0))
        }
        if first.page == last.page && abs(first.top - last.top) < 0.5 {
            let x0 = min(first.x, last.x), x1 = max(first.x, last.x)
            return [(first.page, CGRect(x: x0, y: first.top, width: x1 - x0, height: max(first.height, last.height)))]
        }
        var out: [(page: Int, rect: CGRect)] = []
        let firstColumn = columns(first.page)
        out.append((first.page, CGRect(x: first.x, y: first.top, width: max(0, firstColumn.upperBound - first.x), height: first.height)))
        if first.page == last.page {
            if let middle = band(first.page, first.top + first.height, last.top) { out.append(middle) }
        } else {
            if let rest = band(first.page, first.top + first.height, margins(first.page).bottom) { out.append(rest) }
            for page in (first.page + 1)..<last.page {
                if let whole = band(page, margins(page).top, margins(page).bottom) { out.append(whole) }
            }
            if let lead = band(last.page, margins(last.page).top, last.top) { out.append(lead) }
        }
        let lastColumn = columns(last.page)
        out.append((last.page, CGRect(x: lastColumn.lowerBound, y: last.top, width: max(0, last.x - lastColumn.lowerBound), height: last.height)))
        return out
    }
}

/// The canvas's accessibility (VoiceOver), D2 build-out.
enum DocsAccessibility {
    /// The heading level a paragraph style gives (`Heading1`…`Heading9`, "Heading 1", Title = 1), or
    /// nil for body text.
    static func headingLevel(style: String?) -> Int? {
        guard let style else { return nil }
        let name = style.replacingOccurrences(of: " ", with: "").lowercased()
        if name == "title" { return 1 }
        guard name.hasPrefix("heading"), let level = Int(name.dropFirst("heading".count)), (1...9).contains(level) else { return nil }
        return level
    }
}

/// WordCraft's paragraph and character state in the Docs model's words, for the chrome's toggles
/// (D2: the format sheet, the ribbon and the keyboard bar show what WordCraft has at the caret).
/// Android: DocsParagraphState in DocsCanvasModel.kt.
enum DocsParagraphState {
    /// WordCraft's `Align` ("left", "center", "right", "justify", "distribute") as the Docs model's
    /// `w:jc` ("both" for justify).
    static func align(_ wordcraft: String?) -> String? {
        switch wordcraft {
        case nil: nil
        case "justify": "both"
        default: wordcraft
        }
    }

    /// A list level's OOXML number format: bullets, else a numbered list.
    static func listKind(_ format: String?) -> DocsListKind? {
        guard let format else { return nil }
        return format == "bullet" ? .bullet : .number
    }

    static func vertAlign(superscript: Bool?, subscript isSubscript: Bool?) -> String? {
        if superscript == true { return "superscript" }
        if isSubscript == true { return "subscript" }
        return nil
    }

    /// WordCraft's size in points as half points.
    static func halfPoints(_ points: Double?) -> Int? { points.map { Int(($0 * 2).rounded()) } }
}
