import XCTest
@testable import Senko

/// Galleries and colour swatches (spec §4.4; plan ruling 5). Android twin: SlideGalleryTest.kt.
final class SlideGalleryTests: XCTestCase {
    static let catalogJSON = """
    {"galleries": {
     "shapes": [{"name":"rect","label":"Rectangle","category":"Rectangles"},
                {"name":"mysteryShape","label":"Mystery Shape","category":"Flowchart"},
                {"name":"wave","label":"","category":"Stars and Banners"},
                {"name":"","label":"broken"}],
     "layouts": [{"name":"Title Slide","label":"Office Theme · Title Slide","id":1},
                 {"name":"Title and Content","label":"Office Theme · Title and Content","id":2},
                 {"name":"Vertical Title and Text","label":"Office Theme · Vertical Title and Text","id":"lay9"}],
     "themes": [{"name":"Office","major":"Aptos Display","minor":"Aptos","colors":["#0E2841","#E8E8E8","#156082","#E97132","#196B24","#0F9ED5"]},
                {"name":"Bare","major":"","minor":"","colors":[]}],
     "colorSchemes": ["Office","Grayscale","Ocean","Mystery"],
     "fontSchemes": [{"name":"Office","major":"Aptos Display","minor":"Aptos"}],
     "transitions": [{"id":"fade","label":"Fade","category":"Subtle","duration":700,"options":["smoothly","throughBlack"]}],
     "animations": [{"id":"fade","label":"Fade","class":"entr","options":[]},
                    {"id":"fadeOut","label":"Fade","class":"exit","options":[]},
                    {"id":"mystery","label":"","class":"mediacall","options":[]}],
     "tableStyles": [{"name":"{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}","label":"Medium Style 2 - Accent 1"}]
    }}
    """
    private func catalog() throws -> DeckValue { try JSONDecoder().decode(DeckValue.self, from: Data(Self.catalogJSON.utf8)) }

    /// Walks up from this file to the directory holding `src/shared/core/decks/engine/controls.json`.
    private static func controlsURL(file: StaticString = #filePath) throws -> URL {
        let relative = "src/shared/core/decks/engine/controls.json"
        var dir = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
        while dir.path != "/" {
            let candidate = dir.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            dir = dir.deletingLastPathComponent()
        }
        throw NSError(domain: "SlideGalleryTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(relative) not found in any parent of \(file)"])
    }

    /// Walks up from this file to the repo root and returns `relative` under it.
    private static func sharedURL(_ relative: String, file: StaticString = #filePath) throws -> URL {
        var dir = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
        while dir.path != "/" {
            let candidate = dir.appendingPathComponent(relative)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            dir = dir.deletingLastPathComponent()
        }
        throw NSError(domain: "SlideGalleryTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(relative) not found"])
    }

    func testShapesDrawCommonPresetsAndLabelTheRest() throws {
        let tiles = SlideGallery.tiles(.shapes, catalog: try catalog())
        XCTAssertEqual(tiles.map(\.key), ["rect", "mysteryShape", "wave"], "an entry with no name is dropped")
        XCTAssertEqual(tiles[0].label, "Rectangle")
        XCTAssertTrue(tiles[0].drawn)
        XCTAssertEqual(tiles[0].section, "Rectangles")
        XCTAssertEqual(tiles[0].params, ["preset": .string("rect")])
        XCTAssertFalse(tiles[1].drawn, "an unknown preset is a labelled placeholder")
        XCTAssertEqual(tiles[1].label, "Mystery Shape")
        XCTAssertTrue(tiles[2].drawn, "every engine preset draws its glyph (S4 critique #1)")
        XCTAssertEqual(tiles[2].label, "wave", "no label: the name")
    }

    /// S4 critique #1: every preset the engine's Shapes gallery offers draws its own glyph (never the placeholder), the
    /// generated table matches the shared one, and no two neighbours in a category draw the same outline.
    func testEveryEnginePresetDrawsItsOwnGlyph() throws {
        let data = try Data(contentsOf: Self.sharedURL("src/shared/decks/ui/shape-glyphs.json"))
        let glyphs = try JSONDecoder().decode(DeckValue.self, from: data)["glyphs"].array
        XCTAssertEqual(glyphs.count, 183, "the pinned engine's 183 presets")
        XCTAssertEqual(Set(SlideShapeGlyph.table.keys), Set(glyphs.map { $0["name"].text }))
        let names = try JSONDecoder().decode(DeckValue.self, from: Data(contentsOf: Self.sharedURL("src/shared/decks/ui/command-names.json")))
        guard case .object(let labels) = names["galleries"]["shapes"] else { return XCTFail("no shape labels") }
        XCTAssertEqual(Set(glyphs.map { $0["label"].text }), Set(labels.keys), "one glyph per gallery label")
        let catalog = DeckValue.object(["galleries": .object(["shapes": .array(glyphs.map {
            .object(["name": $0["name"], "label": $0["label"], "category": $0["category"]])
        })])])
        let tiles = SlideGallery.tiles(.shapes, catalog: catalog)
        XCTAssertEqual(tiles.count, 183)
        for (tile, glyph) in zip(tiles, glyphs) {
            XCTAssertTrue(tile.drawn, "\(tile.key) is a placeholder")
            let outline = try XCTUnwrap(SlideShapeGlyph.table[tile.key])
            XCTAssertEqual(outline.fill, glyph["fill"].text, tile.key)
            XCTAssertEqual(outline.stroke, glyph["stroke"].text, tile.key)
            XCTAssertEqual(outline.evenOdd, glyph["evenOdd"] == .bool(true), tile.key)
            XCTAssertEqual([outline.box.minX, outline.box.minY, outline.box.width, outline.box.height].map(Double.init),
                           glyph["box"].array.map(\.number), tile.key)
            let path = SlideShapeGlyph(tile.key).path(in: CGRect(x: 0, y: 0, width: 70, height: 50))
            XCTAssertFalse(path.isEmpty, tile.key)
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 70, height: 50).insetBy(dx: 0.5, dy: 0.5).contains(path.boundingRect.insetBy(dx: 0.01, dy: 0.01)), "\(tile.key) fits its tile")
        }
        for (a, b) in zip(glyphs, glyphs.dropFirst()) where a["category"] == b["category"] {
            XCTAssertFalse(a["fill"] == b["fill"] && a["stroke"] == b["stroke"], "\(a["name"].text) and \(b["name"].text) look alike")
        }
        XCTAssertFalse(SlideGallery.drawnShapes.contains("mysteryShape"), "an unknown preset stays a placeholder")
    }

    /// Fix round 1 M3: the glyph generator reads the engine's pin, so a moved pin fails here until the glyphs are regenerated.
    /// Android twin: theGlyphGeneratorPinsTheEnginesRev.
    func testTheGlyphGeneratorPinsTheEnginesRev() throws {
        func revs(_ path: String) throws -> Set<String> {
            let text = try String(contentsOf: Self.sharedURL(path), encoding: .utf8)
            let regex = try NSRegularExpression(pattern: #"deckcraft[-\w]* = \{ git = "[^"]+", rev = "([0-9a-f]{40})" \}"#)
            return Set(regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } })
        }
        let engine = try revs("src/shared/core/decks/engine/Cargo.toml")
        XCTAssertEqual(engine.count, 1, "one engine pin")
        XCTAssertEqual(try revs("scripts/office/slides_shape_glyphs/Cargo.toml"), engine, "regenerate the glyphs at the engine's pin (scripts/office/slides_shape_glyphs/README.md)")
        let comment = try JSONDecoder().decode(DeckValue.self, from: Data(contentsOf: Self.sharedURL("src/shared/decks/ui/shape-glyphs.json")))["_comment"].text
        XCTAssertTrue(comment.contains("deckcraft \(engine.first?.prefix(7) ?? "")"))
    }

    func testLayoutsSketchByNameAndRunTheirCommand() throws {
        let tiles = SlideGallery.tiles(.newSlide, catalog: try catalog())
        XCTAssertEqual(tiles.map(\.key), ["1", "2", "lay9"])
        XCTAssertEqual(tiles.map(\.sketch), [.title, .titleContent, nil])
        XCTAssertEqual(tiles.map(\.drawn), [true, true, false])
        XCTAssertEqual(tiles[0].params, ["layout": .number(1)])
        XCTAssertEqual(tiles[2].params, ["layout": .string("lay9")])
        XCTAssertEqual(SlideGallery.newSlide.command, "slide.new")
        XCTAssertEqual(SlideGallery.slideLayout.command, "slide.layout")
        XCTAssertEqual(SlideGallery.tiles(.slideLayout, catalog: try catalog()), tiles)
        XCTAssertEqual(SlideGallery.layoutSketch("Comparison"), .comparison)
        XCTAssertEqual(SlideGallery.layoutSketch("Two Content"), .twoContent)
        XCTAssertEqual(SlideGallery.layoutSketch("Section Header"), .section)
        XCTAssertEqual(SlideGallery.layoutSketch("Blank"), .blank)
        XCTAssertEqual(SlideGallery.layoutSketch("Title Only"), .titleOnly)
        XCTAssertEqual(SlideGallery.layoutSketch("Picture with Caption"), .picture)
        XCTAssertEqual(SlideGallery.layoutSketch("Content with Caption"), .caption)
    }

    func testThemesColorsAndFonts() throws {
        let c = try catalog()
        let themes = SlideGallery.tiles(.themes, catalog: c)
        XCTAssertEqual(themes.map(\.drawn), [true, false], "a theme with no colours is a placeholder")
        XCTAssertEqual(themes[0].font, "Aptos Display")
        XCTAssertEqual(themes[0].colors.count, 6)
        XCTAssertEqual(themes[0].params, ["name": .string("Office")])
        let colors = SlideGallery.tiles(.colors, catalog: c)
        XCTAssertEqual(colors.map(\.key), ["Office", "Grayscale", "Ocean", "Mystery"])
        XCTAssertEqual(colors[0].colors.count, 6, "a scheme borrows the colours of the theme of the same name")
        XCTAssertEqual(colors.map(\.drawn), [true, true, true, false], "the engine's extra built-in schemes draw from the static table; an unknown one is a placeholder")
        XCTAssertEqual(colors[1].params, ["name": .string("Grayscale")])
        XCTAssertEqual(colors[2].colors, ["#000000", "#FFFFFF", "#13293D", "#E8F1F2", "#006494", "#247BA0", "#1B98E0", "#6CC1E8", "#13293D", "#0B3954", "#1B98E0", "#6CC1E8"],
                       "Ocean has no theme in this catalog: the engine's colours")
        let fonts = SlideGallery.tiles(.fonts, catalog: c)
        XCTAssertEqual(fonts.first?.font, "Aptos Display")
        XCTAssertEqual(fonts.first?.params, ["name": .string("Office")])
    }

    func testAllBuiltinSchemesDrawFromTheTableAndThemeColoursUppercase() throws {
        let expected: [(String, String)] = [
            ("Grayscale", "000000 FFFFFF 000000 F8F8F8 DDDDDD B2B2B2 969696 808080 5F5F5F 4D4D4D 5F5F5F 919191"),
            ("Ocean", "000000 FFFFFF 13293D E8F1F2 006494 247BA0 1B98E0 6CC1E8 13293D 0B3954 1B98E0 6CC1E8"),
            ("Sunset", "2B2118 FFFFFF 6F1A07 FFF3E6 FF9F1C FFBF69 CB997E E76F51 F4A261 2A9D8F E76F51 2A9D8F"),
            ("Forest", "1B1B1B FFFFFF 283618 FEFAE0 606C38 DDA15E BC6C25 283618 8A9A5B 4F772D 606C38 BC6C25"),
            ("Berry", "1F0A1D FFFFFF 4A1942 F7E8F3 893168 C6426E EB6A8F 4A1942 7D7ABC 56A3A6 893168 56A3A6"),
        ]
        let names = expected.map { "\"\($0.0)\"" }.joined(separator: ",")
        let json = "{\"galleries\":{\"colorSchemes\":[\(names)]}}"
        let c = try JSONDecoder().decode(DeckValue.self, from: Data(json.utf8))
        let tiles = SlideGallery.tiles(.colors, catalog: c)
        XCTAssertEqual(tiles.map(\.key), expected.map(\.0))
        for (tile, row) in zip(tiles, expected) {
            XCTAssertEqual(tile.colors, row.1.split(separator: " ").map { "#" + $0 }, row.0)
            XCTAssertEqual(tile.colors.count, 12)
            XCTAssertTrue(tile.drawn)
        }
        let lower = ##"{"galleries":{"themes":[{"name":"T","colors":["#0e2841","#e8e8e8","#156082","#e97132"]}]}}"##
        let themes = SlideGallery.tiles(.themes, catalog: try JSONDecoder().decode(DeckValue.self, from: Data(lower.utf8)))
        XCTAssertEqual(themes[0].colors, ["#0E2841", "#E8E8E8", "#156082", "#E97132"], "theme hex is uppercased")
    }

    func testTransitionsAnimationsAndTableStyles() throws {
        let c = try catalog()
        let transitions = SlideGallery.tiles(.transitions, catalog: c)
        XCTAssertEqual(transitions.first?.params, ["kind": .string("fade")])
        XCTAssertEqual(transitions.first?.section, "Subtle")
        let animations = SlideGallery.tiles(.animations, catalog: c)
        XCTAssertEqual(animations.map(\.key), ["entrance.fade", "exit.fadeOut"], "the same id can be in two classes; media calls and unknown classes can't be applied, so they're left out")
        XCTAssertEqual(animations[0].params, ["effect": .string("fade"), "class": .string("entrance")])
        let styles = SlideGallery.tiles(.tableStyles, catalog: c)
        XCTAssertEqual(styles.first?.label, "Medium Style 2 - Accent 1")
        XCTAssertEqual(styles.first?.drawn, false)
        XCTAssertEqual(styles.first?.params, ["style": .string("{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}")])
    }

    /// Review Focus 4: no galleries at all, or an empty one, is an empty list (the view shows "No items").
    func testMissingGalleriesAreEmpty() throws {
        for gallery in SlideGallery.allCases {
            XCTAssertEqual(SlideGallery.tiles(gallery, catalog: .null), [])
            XCTAssertEqual(SlideGallery.tiles(gallery, catalog: .object(["galleries": .object([:])])), [])
        }
    }

    func testGalleryAndSwatchCommandsAreInTheCatalog() throws {
        let data = try Data(contentsOf: Self.controlsURL())
        let catalog = try JSONDecoder().decode(DeckValue.self, from: data)
        let ids = Set(catalog["controls"].array.map { $0["id"].text })
        for gallery in SlideGallery.allCases { XCTAssertTrue(ids.contains(gallery.command), gallery.command) }
        let labels = Set(catalog["controls"].array.map { $0["label"].text })
        for kind in SlideSwatches.Kind.allCases {
            XCTAssertTrue(ids.contains(SlideSwatches.command(kind)), SlideSwatches.command(kind))
            XCTAssertTrue(labels.contains(SlideSwatches.customLabel(kind)), "Custom… opens \(SlideSwatches.customLabel(kind))")
        }
    }

    func testSwatchChoicesAndParams() {
        XCTAssertEqual(SlideSwatches.choices(.text).first, .init(name: "Automatic", hex: nil))
        XCTAssertEqual(SlideSwatches.choices(.text).count, 10)
        XCTAssertEqual(SlideSwatches.choices(.highlight).map(\.hex), [nil, "FFFF00", "00FF00", "00FFFF", "FF00FF", "FF0000", "0000FF", "C0C0C0"])
        XCTAssertEqual(SlideSwatches.choices(.fill).prefix(3).map(\.name), ["No Fill", "White", "Light Gray"])
        XCTAssertEqual(SlideSwatches.choices(.line).first?.name, "No Outline")
        XCTAssertEqual(SlideSwatches.params(.text, hex: nil), ["color": .string("tx1")])
        XCTAssertEqual(SlideSwatches.params(.text, hex: "C00000"), ["color": .string("#C00000")])
        XCTAssertEqual(SlideSwatches.params(.highlight, hex: nil), [:], "absent colour = no highlight")
        XCTAssertEqual(SlideSwatches.params(.fill, hex: nil), ["none": .bool(true)])
        XCTAssertEqual(SlideSwatches.params(.line, hex: nil), ["none": .bool(true)])
        XCTAssertEqual(SlideSwatches.params(.shading, hex: "4472C4"), ["color": .string("#4472C4")])
        XCTAssertEqual(SlideSwatches.params(.background, hex: nil), ["reset": .bool(true)])
        XCTAssertEqual(SlideSwatches.command(.shading), "table.cellFill")
        XCTAssertEqual(SlideSwatches.normalized("#c26742"), "C26742")
        XCTAssertEqual(SlideSwatches.normalized(" C26742 "), "C26742")
        XCTAssertNil(SlideSwatches.normalized("#C2674"))
        XCTAssertNil(SlideSwatches.normalized("accent1"))
        XCTAssertNil(SlideSwatches.normalized("+12345"), "a sign is not a hex digit")
        XCTAssertNil(SlideSwatches.normalized("#C267420"))
        XCTAssertNil(SlideSwatches.normalized("٠٠٠٠٠٠"), "non-ASCII digits")
        for kind in SlideSwatches.Kind.allCases {
            let hexes = SlideSwatches.choices(kind).compactMap(\.hex)
            XCTAssertEqual(Set(hexes).count, hexes.count, "\(kind): no duplicate swatch")
            XCTAssertNil(SlideSwatches.choices(kind).first?.hex, "\(kind): the first choice is automatic / none")
        }
    }
}
