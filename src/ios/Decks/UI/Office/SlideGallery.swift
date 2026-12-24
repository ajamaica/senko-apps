import Foundation

/// The galleries the ribbon, the Aa sheet and the + grid show (spec §4.4), from the catalog's `galleries`: one tile
/// per entry with the params of the command that applies it. Tiles are drawn natively (plan ruling 5; the engine
/// has no gallery thumbnails): `drawn` false is a labelled placeholder tile. The icons are the one gallery that isn't in
/// the catalog: the `ui.icons` query lists them (`iconTiles`). Pure; Android twin SlideGallery.kt.
enum SlideGallery: String, CaseIterable {
    case newSlide, slideLayout, shapes, themes, colors, fonts, transitions, animations, tableStyles, icons, variants

    /// The catalog's `galleries` key.
    var key: String {
        switch self {
        case .newSlide, .slideLayout: "layouts"
        case .shapes: "shapes"
        case .themes: "themes"
        case .colors: "colorSchemes"
        case .fonts: "fontSchemes"
        case .transitions: "transitions"
        case .animations: "animations"
        case .tableStyles: "tableStyles"
        case .icons: "icons"
        case .variants: "variants"
        }
    }

    /// The command a tile runs (shapes add DeckPlacement's `rect`).
    var command: String {
        switch self {
        case .newSlide: "slide.new"
        case .slideLayout: "slide.layout"
        case .shapes: "shape.insert"
        case .themes: "design.theme"
        case .colors: "design.colors"
        case .fonts: "design.fonts"
        case .transitions: "transition.set"
        case .animations: "animation.set"
        case .tableStyles: "table.style"
        case .icons: "insert.icon"
        case .variants: "design.variant"
        }
    }

    /// A layout tile's schematic, by the layout's name.
    enum Sketch: String { case title, titleContent, twoContent, comparison, titleOnly, blank, section, picture, caption }

    struct Tile: Equatable, Hashable {
        /// Unique within the gallery; the tile's id is `<owner>.<tool>.<key>`.
        var key: String
        var label: String
        /// The heading the tile groups under (shape category, transition category, animation class).
        var section: String?
        /// False: a labelled placeholder tile.
        var drawn: Bool
        /// `#RRGGBB`, for theme and colour-scheme tiles.
        var colors: [String] = []
        /// The major font a theme or font-scheme tile draws "Aa" in.
        var font: String?
        var sketch: Sketch?
        /// An icon's outline (SlideIconPath) and its stroke width in the 24-point box.
        var path: String?
        var stroke: Double = 2
        /// Draws the colours alone, as a strip of swatches (a theme variant).
        var strip = false
        /// The one in use now (the theme's current variant): drawn selected.
        var current = false
        var params: [String: DeckValue]
    }

    /// The presets the views draw: every preset the engine's gallery offers (S4 critique #1); any other is a placeholder.
    static let drawnShapes: Set<String> = Set(SlideShapeGlyph.table.keys)

    /// `animation.list`'s classes as `animation.set` takes them.
    static let animationClasses = ["entr": "entrance", "emph": "emphasis", "exit": "exit", "path": "motionPath"]

    /// DeckCraft's `builtin_color_schemes()` beyond the themes (model/src/theme.rs, pinned 99f845c), lowercased name to
    /// `#RRGGBB` in the engine's order: a scheme with no theme of the same name draws these.
    static let builtinSchemeColors: [String: [String]] = [
        "grayscale": ["000000", "FFFFFF", "000000", "F8F8F8", "DDDDDD", "B2B2B2", "969696", "808080", "5F5F5F", "4D4D4D", "5F5F5F", "919191"],
        "ocean": ["000000", "FFFFFF", "13293D", "E8F1F2", "006494", "247BA0", "1B98E0", "6CC1E8", "13293D", "0B3954", "1B98E0", "6CC1E8"],
        "sunset": ["2B2118", "FFFFFF", "6F1A07", "FFF3E6", "FF9F1C", "FFBF69", "CB997E", "E76F51", "F4A261", "2A9D8F", "E76F51", "2A9D8F"],
        "forest": ["1B1B1B", "FFFFFF", "283618", "FEFAE0", "606C38", "DDA15E", "BC6C25", "283618", "8A9A5B", "4F772D", "606C38", "BC6C25"],
        "berry": ["1F0A1D", "FFFFFF", "4A1942", "F7E8F3", "893168", "C6426E", "EB6A8F", "4A1942", "7D7ABC", "56A3A6", "893168", "56A3A6"],
    ].mapValues { $0.map { "#" + $0 } }

    static func layoutSketch(_ name: String) -> Sketch? {
        let n = name.lowercased()
        if n.contains("comparison") { return .comparison }
        if n.contains("two") { return .twoContent }
        if n.contains("section") { return .section }
        if n.contains("picture") { return .picture }
        if n.contains("caption") { return .caption }
        if n.contains("blank") { return .blank }
        if n.contains("title only") { return .titleOnly }
        if n.contains("title slide") { return .title }
        if n.contains("content") { return .titleContent }
        return nil
    }

    static func tiles(_ gallery: SlideGallery, catalog: DeckValue) -> [Tile] {
        let entries = catalog["galleries"][gallery.key].array
        let themes = catalog["galleries"]["themes"].array
        return entries.compactMap { entry -> Tile? in
            switch gallery {
            case .shapes:
                let name = entry["name"].text
                guard !name.isEmpty else { return nil }
                return Tile(key: name, label: SlideCatalogNames.word(label(entry, name)), section: nonEmpty(entry["category"].text).map(SlideCatalogNames.word),
                            drawn: drawnShapes.contains(name), params: ["preset": .string(name)])
            case .newSlide, .slideLayout:
                let id = entry["id"]
                let key: String
                switch id {
                case .number(let n):
                    // A layout id is a whole number; anything else can't be sent back to the engine.
                    guard n == n.rounded(), abs(n) < 1e15 else { return nil }
                    key = String(Int(n))
                case .string(let s): key = s
                default: return nil
                }
                guard !key.isEmpty else { return nil }
                let name = entry["name"].text
                let sketch = layoutSketch(name)
                return Tile(key: key, label: label(entry, name), section: nil, drawn: sketch != nil, sketch: sketch, params: ["layout": id])
            case .themes:
                let name = entry["name"].text
                guard !name.isEmpty else { return nil }
                let colors = hexColors(entry["colors"])
                return Tile(key: name, label: name, section: nil, drawn: colors.count >= 4, colors: colors,
                            font: nonEmpty(entry["major"].text), params: ["name": .string(name)])
            case .colors:
                guard case .string(let name) = entry, !name.isEmpty else { return nil }
                let colors = themes.first { $0["name"].text.caseInsensitiveCompare(name) == .orderedSame }.map { hexColors($0["colors"]) } ?? builtinSchemeColors[name.lowercased()] ?? []
                return Tile(key: name, label: name, section: nil, drawn: colors.count >= 4, colors: colors, params: ["name": .string(name)])
            case .fonts:
                let name = entry["name"].text
                guard !name.isEmpty else { return nil }
                return Tile(key: name, label: name, section: nil, drawn: true, font: nonEmpty(entry["major"].text), params: ["name": .string(name)])
            case .transitions:
                let id = entry["id"].text
                guard !id.isEmpty else { return nil }
                return Tile(key: id, label: SlideCatalogNames.word(label(entry, id), context: "transition"), section: nonEmpty(entry["category"].text).map(SlideCatalogNames.word),
                            drawn: true, params: ["kind": .string(id)])
            case .animations:
                let id = entry["id"].text
                guard !id.isEmpty else { return nil }
                let engineClass = entry["class"].text
                // Classes animation.set can't take (media calls, unknown) aren't offered.
                let cls = animationClasses[engineClass]
                guard let cls else { return nil }
                let params: [String: DeckValue] = ["effect": .string(id), "class": .string(cls)]
                return Tile(key: cls + "." + id, label: SlideCatalogNames.word(label(entry, id)), section: cls, drawn: true, params: params)
            case .tableStyles:
                let name = entry["name"].text
                guard !name.isEmpty else { return nil }
                return Tile(key: name, label: SlideCatalogNames.word(label(entry, name)), section: nil, drawn: false, params: ["style": .string(name)])
            case .icons:
                return iconTile(entry)
            case .variants:
                // A variant's `name` is its index, the number `design.variant` takes.
                guard case .number(let index) = entry["name"], index == index.rounded(), index >= 0, index < 1e9 else { return nil }
                let colors = hexColors(entry["colors"])
                let key = String(Int(index))
                return Tile(key: key, label: label(entry, key), section: nil, drawn: !colors.isEmpty, colors: colors, strip: true,
                            current: entry["current"].flag, params: ["index": .number(index)])
            }
        }
    }

    /// The Icons gallery's tiles from `ui.icons`, in its order, under their category headings. A label is the catalog's
    /// option name for the icon, else the engine's own. `search` keeps the icons whose label, name or category has it.
    static func iconTiles(_ icons: DeckValue, search: String = "") -> [Tile] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return icons.array.compactMap(iconTile).filter { tile in
            query.isEmpty || [tile.label, tile.key, tile.section ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private static func iconTile(_ entry: DeckValue) -> Tile? {
        let name = entry["name"].text, path = entry["path"].text
        guard !name.isEmpty else { return nil }
        return Tile(key: name, label: SlideCatalogNames.option(name, fallback: label(entry, name)),
                    section: nonEmpty(entry["category"].text).map(SlideCatalogNames.word),
                    drawn: !SlideIconPath.parse(path).isEmpty, path: path, stroke: entry["stroke"] == .null ? 2 : entry["stroke"].number,
                    params: ["name": .string(name)])
    }

    /// Only well-formed "#RRGGBB" strings (uppercased); anything else in the list is dropped.
    private static func hexColors(_ value: DeckValue) -> [String] {
        value.array.compactMap { entry in
            guard case .string(let s) = entry, s.hasPrefix("#"), s.utf8.count == 7, let hex = SlideSwatches.normalized(s) else { return nil }
            return "#" + hex
        }
    }
    private static func label(_ entry: DeckValue, _ fallback: String) -> String { nonEmpty(entry["label"].text) ?? fallback }
    private static func nonEmpty(_ text: String) -> String? { text.isEmpty ? nil : text }
}
