import Foundation

/// The tool panel's tabs (spec §4.3): by selection, text/shape → Text · Shape · Arrange; table → Table · Text;
/// picture → Picture · Arrange; chart → Chart · Arrange; nothing → Slide · Design · Animate.
enum SlidesFormatTab: String, CaseIterable, Hashable {
    case text, shape, arrange, table, picture, chart, slide, design, animate

    var id: String { "slides.format.tab." + rawValue }

    /// The panel's tab for a ribbon tab when a window turns narrow (spec §4.1); nil where the panel has no such tab.
    init?(carrying ribbon: SlideRibbon.Tab) {
        switch ribbon {
        case .home: self = .text
        case .design: self = .design
        case .animate: self = .animate
        case .shape: self = .shape
        case .picture: self = .picture
        case .table: self = .table
        case .chart: self = .chart
        case .insert, .slideShow, .review, .view: return nil
        }
    }

    /// The open tab after the selection changed: kept when the new selection has it, else the first.
    static func resolve(_ current: SlidesFormatTab?, in tabs: [SlidesFormatTab]) -> SlidesFormatTab {
        if let current, tabs.contains(current) { return current }
        return tabs.first ?? .slide
    }
}

/// The selection as the ribbon and the tool panel show it (spec §6): its kind, the context tab it opens, the
/// panel's tabs, and the text state from the engine's `format.state` (read only for text, shapes and tables) and the
/// one selected shape's solid fill. Unknown values stay nil (a neutral control), never a guess. Pure; pinned by
/// src/shared/decks/ui/selection-cases.json. Android twin: decks/office/SlideSelectionFormat.kt.
struct SlideSelectionFormat: Equatable {
    enum Kind: String { case none, text, shape, line, picture, media, table, chart, mixed, other }
    enum Context: String { case shape, picture, table, chart }
    enum Align: String { case left, center, right, justify }

    var kind = Kind.none
    var editingText = false
    var font: String?
    var size: Double?
    var bold = false
    var italic = false
    var underline = false
    var strike = false
    var align: Align?
    var bullets = false
    var numbering = false
    /// `RRGGBB`; nil for none, a gradient, a picture, several shapes or anything not a shape.
    var fill: String?

    /// The ribbon's context tab (video and audio use Picture; groups, ink and objects have none).
    var context: Context? {
        switch kind {
        case .text, .shape, .line, .mixed: .shape
        case .picture, .media: .picture
        case .table: .table
        case .chart: .chart
        case .none, .other: nil
        }
    }

    var phoneTabs: [SlidesFormatTab] {
        switch kind {
        case .none: [.slide, .design, .animate]
        case .text, .shape: [.text, .shape, .arrange]
        case .line, .mixed: [.shape, .arrange]
        case .picture, .media: [.picture, .arrange]
        case .table: [.table, .text]
        case .chart: [.chart, .arrange]
        case .other: [.arrange]
        }
    }

    /// The panel's tab a new opening starts on: Text while editing text, else the first.
    var phoneTab: SlidesFormatTab { editingText && phoneTabs.contains(.text) ? .text : phoneTabs[0] }

    private static let aligns: [String: Align] = ["l": .left, "ctr": .center, "r": .right, "just": .justify]

    static func of(state: DeckValue, format: DeckValue) -> SlideSelectionFormat {
        let selection = state["document"]["selection"]
        let ids = selection["shapes"].array
        let shapes = state["slide"]["shapes"].array.filter { ids.contains($0["id"]) }
        guard !shapes.isEmpty else { return SlideSelectionFormat() }
        let editing = selection["text"] != .null
        var result = SlideSelectionFormat()
        // Shapes, text boxes and placeholders are one family ("text-bearing shape"), so two of them are not mixed.
        let kinds = Set(shapes.map { shape -> String in
            switch shape["kind"].text {
            case "shape", "textBox", "placeholder": "shape"
            case "video", "audio": "media"
            default: shape["kind"].text
            }
        })
        if kinds.count > 1 {
            result.kind = .mixed
        } else {
            switch kinds.first ?? "" {
            case "shape": result.kind = editing ? .text : .shape
            case "connector": result.kind = .line
            case "picture": result.kind = .picture
            case "media": result.kind = .media
            case "table": result.kind = .table
            case "chart": result.kind = .chart
            default: result.kind = .other
            }
        }
        result.editingText = editing && [.text, .table].contains(result.kind)
        if [.text, .shape, .table].contains(result.kind) {
            let font = format["font"].text
            result.font = font.isEmpty ? nil : font
            let size = format["size"].number
            result.size = size > 0 ? size : nil
            result.bold = format["bold"].flag
            result.italic = format["italic"].flag
            result.underline = format["underline"].flag
            result.strike = format["strike"].flag
            result.align = aligns[format["align"].text]
            result.bullets = format["bullets"].flag
            result.numbering = format["numbering"].flag
        }
        if shapes.count == 1, [.text, .shape].contains(result.kind) {
            let fill = shapes[0]["fill"].text
            if fill.count == 7, fill.hasPrefix("#"), fill.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }) {
                result.fill = String(fill.dropFirst()).uppercased()
            }
        }
        return result
    }
}
