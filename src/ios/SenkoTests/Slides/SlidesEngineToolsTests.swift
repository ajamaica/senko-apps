import XCTest
@testable import Senko

/// The pure halves of the engine 0.20 tools: the form's choices, the icon path parser, Find and Replace's rows, Reuse
/// Slides, Compare, Photo Album's limits, the disabled reasons and the deck's guides. Android twin: SlidesEngineToolsTest.kt.
@MainActor
final class SlidesEngineToolsTests: XCTestCase {
    private func value(_ json: String) throws -> DeckValue { try JSONDecoder().decode(DeckValue.self, from: Data(json.utf8)) }

    private static let galleries = """
    {"slides": [{"name":0,"label":"1. Title"},{"name":1,"label":"2. Agenda"}],
     "guides": [],
     "variants": [{"name":0,"label":"Variant 1","colors":["#112233","#445566"],"current":false},
                  {"name":1,"label":"Variant 2","colors":["#AABBCC"],"current":true},
                  {"name":"x","label":"broken"}],
     "diagramNodes": [{"name":0,"label":"1. Point"},{"name":1,"label":"  2. Sub point"}],
     "designIdeas": ["pictureLeft","titleBand"],
     "themes": [{"name":"Office","colors":[]}]}
    """

    // MARK: Form choices

    func testAGalleryWithNumericNamesSendsNumbers() throws {
        let field = try value(#"{"key":"index","type":"choice","gallery":"diagramNodes"}"#)
        let options = SlideFormChoices.options(field, control: .null, galleries: try value(Self.galleries))
        XCTAssertEqual(options.map(\.value), [.number(0), .number(1)])
        XCTAssertEqual(options.map(\.label), ["1. Point", "  2. Sub point"])
        XCTAssertEqual(SlideFormChoices.initial(field, options: options), .number(0))
    }

    func testAFieldWithOptionsAndAGalleryOffersTheGallerysTokens() throws {
        let field = try value(#"{"key":"idea","type":"choice","gallery":"designIdeas","options":["titleBand","pictureLeft","pictureRight","bigNumber"]}"#)
        let options = SlideFormChoices.options(field, control: .null, galleries: try value(Self.galleries))
        XCTAssertEqual(options.map(\.value), [.string("pictureLeft"), .string("titleBand")], "the gallery's, in its order")
        XCTAssertEqual(options.map(\.label), ["pictureLeft", "titleBand"].map { SlideCatalogNames.option($0) })
    }

    func testAnEmptyOrMissingGalleryIsNoOptionsAndNoInitialValue() throws {
        let galleries = try value(Self.galleries)
        for gallery in ["guides", "nowhere"] {
            let field = try value(#"{"key":"index","type":"choice","gallery":"\#(gallery)"}"#)
            let options = SlideFormChoices.options(field, control: .null, galleries: galleries)
            XCTAssertTrue(options.isEmpty)
            XCTAssertNil(SlideFormChoices.initial(field, options: options))
        }
        let ideas = try value(#"{"key":"idea","type":"choice","gallery":"designIdeas","options":["pictureLeft"]}"#)
        XCTAssertTrue(SlideFormChoices.options(ideas, control: .null, galleries: try value(#"{"designIdeas":[]}"#)).isEmpty)
        XCTAssertTrue(SlideFormChoices.options(ideas, control: .null, galleries: .null).isEmpty)
    }

    func testNumericOptionsKeepTheirNumbersAndReadAsWholeNumbers() throws {
        let field = try value(#"{"key":"ppi","type":"choice","options":[330,220,96.5]}"#)
        let options = SlideFormChoices.options(field, control: .null, galleries: .null)
        XCTAssertEqual(options.map(\.value), [.number(330), .number(220), .number(96.5)])
        XCTAssertEqual(SlideFormChoices.token(.number(330)), "330")
        XCTAssertEqual(SlideFormChoices.token(.number(96.5)), "96.5")
        XCTAssertEqual(SlideFormChoices.token(.string("fade")), "fade")
    }

    func testAnOptionalChoiceStartsUnsetAndADefaultWins() throws {
        let options = [SlideFormChoices.Option(label: "A", value: .string("a"))]
        XCTAssertNil(SlideFormChoices.initial(try value(#"{"key":"k","type":"choice","optional":true}"#), options: options))
        XCTAssertEqual(SlideFormChoices.initial(try value(#"{"key":"k","type":"choice","optional":true,"default":"b"}"#), options: options), .string("b"))
        XCTAssertEqual(SlideFormChoices.initial(try value(#"{"key":"k","type":"choice"}"#), options: options), .string("a"))
    }

    func testObjectGalleriesKeepTheirIdsAndNames() throws {
        let galleries = try value(#"{"transitions":[{"id":"fade","label":"Fade","options":["smoothly"]}],"themes":[{"name":"Office"},{"label":"no value"}]}"#)
        let kind = try value(#"{"key":"kind","type":"choice","gallery":"transitions"}"#)
        XCTAssertEqual(SlideFormChoices.options(kind, control: .null, galleries: galleries).map(\.value), [.string("fade")])
        let theme = try value(#"{"key":"name","type":"choice","gallery":"themes"}"#)
        XCTAssertEqual(SlideFormChoices.options(theme, control: .null, galleries: galleries).map(\.label), ["Office"], "an entry with no value is left out")
        let option = try value(#"{"key":"option","type":"choice"}"#)
        let control = try value(#"{"id":"transition.set"}"#)
        XCTAssertEqual(SlideFormChoices.options(option, control: control, galleries: galleries, values: ["kind": .string("fade")]).map(\.value), [.string("smoothly")])
    }

    // MARK: Icon paths

    func testTheParserReadsTheFiveCommands() {
        let segments = SlideIconPath.parse("M 12 2 L 15.09 8.26 Q 1 2 3 4 C 1 2 3 4 5 6 Z")
        XCTAssertEqual(segments, [.move(CGPoint(x: 12, y: 2)), .line(CGPoint(x: 15.09, y: 8.26)),
                                  .quad(control: CGPoint(x: 1, y: 2), to: CGPoint(x: 3, y: 4)),
                                  .curve(control1: CGPoint(x: 1, y: 2), control2: CGPoint(x: 3, y: 4), to: CGPoint(x: 5, y: 6)), .close])
    }

    func testTheParserTakesTouchingLettersCommasRepeatsAndNegatives() {
        XCTAssertEqual(SlideIconPath.parse("M1,2L3,4 5,6Z"),
                       [.move(CGPoint(x: 1, y: 2)), .line(CGPoint(x: 3, y: 4)), .line(CGPoint(x: 5, y: 6)), .close])
        XCTAssertEqual(SlideIconPath.parse("M 1 2 3 4"), [.move(CGPoint(x: 1, y: 2)), .line(CGPoint(x: 3, y: 4))], "numbers after M's pair are lines")
        XCTAssertEqual(SlideIconPath.parse("M -1.5 2e1"), [.move(CGPoint(x: -1.5, y: 20))])
    }

    func testTheParserSkipsWhatItCannotRead() {
        XCTAssertTrue(SlideIconPath.parse("").isEmpty)
        XCTAssertTrue(SlideIconPath.parse("hello").isEmpty)
        XCTAssertEqual(SlideIconPath.parse("M 1 2 L 3"), [.move(CGPoint(x: 1, y: 2))], "a command short of numbers draws nothing")
        XCTAssertEqual(SlideIconPath.parse("M 1 2 A 5 5 0 0 1 9 9 L 3 4"), [.move(CGPoint(x: 1, y: 2)), .line(CGPoint(x: 3, y: 4))], "an arc is not in the engine's set")
    }

    func testAPathScalesFromItsBoxAndKeepsItsStrokeInProportion() {
        let path = SlideIconPath.path(SlideIconPath.parse("M 0 0 L 24 24"), in: CGRect(x: 10, y: 10, width: 48, height: 48))
        XCTAssertEqual(path.boundingRect, CGRect(x: 10, y: 10, width: 48, height: 48))
        XCTAssertEqual(SlideIconPath.lineWidth(2, side: 48), 4)
        XCTAssertEqual(SlideIconPath.lineWidth(2, side: 24), 2)
    }

    // MARK: Icons and variants galleries

    func testIconTilesGroupSearchAndCarryTheirPath() throws {
        let icons = try value("""
        [{"name":"star","label":"Star","category":"Shapes","stroke":2.0,"path":"M 12 2 L 15 8 Z"},
         {"name":"home","label":"Home","category":"Places","stroke":1.5,"path":"M 3 12 L 12 3 L 21 12"},
         {"name":"","label":"broken","category":"Places","path":"M 0 0"},
         {"name":"empty","label":"Empty","category":"Places","path":""}]
        """)
        let tiles = SlideGallery.iconTiles(icons)
        XCTAssertEqual(tiles.map(\.key), ["star", "home", "empty"])
        XCTAssertEqual(tiles[0].params, ["name": .string("star")])
        XCTAssertEqual(tiles[0].path, "M 12 2 L 15 8 Z")
        XCTAssertEqual(tiles[1].stroke, 1.5)
        XCTAssertTrue(tiles[0].drawn)
        XCTAssertFalse(tiles[2].drawn, "nothing to draw: a labelled tile")
        XCTAssertEqual(SlideGallery.iconTiles(icons, search: " HOM ").map(\.key), ["home"])
        XCTAssertEqual(SlideGallery.iconTiles(icons, search: "star").map(\.key), ["star"])
        XCTAssertTrue(SlideGallery.iconTiles(icons, search: "zzz").isEmpty)
        XCTAssertTrue(SlideGallery.iconTiles(.null).isEmpty)
        XCTAssertEqual(SlideGallery.icons.command, "insert.icon")
    }

    func testVariantTilesAreStripsWithTheCurrentOneMarked() throws {
        let tiles = SlideGallery.tiles(.variants, catalog: try value("{\"galleries\": \(Self.galleries)}"))
        XCTAssertEqual(tiles.map(\.key), ["0", "1"], "an entry without a numeric index is left out")
        XCTAssertEqual(tiles.map(\.label), ["Variant 1", "Variant 2"])
        XCTAssertEqual(tiles.map(\.current), [false, true])
        XCTAssertEqual(tiles[1].params, ["index": .number(1)])
        XCTAssertTrue(tiles.allSatisfy(\.strip))
        XCTAssertEqual(tiles[0].colors.count, 2)
        XCTAssertEqual(SlideGallery.variants.command, "design.variant")
    }

    // MARK: Find and Replace

    private func found() throws -> [SlideFind.Match] {
        SlideFind.matches(try value("""
        [{"slide":0,"number":1,"shape":4,"cell":null,"para":0,"start":6,"end":11,"notes":false,"before":"Hello ","match":"world","after":" again"},
         {"slide":2,"number":3,"shape":7,"cell":[1,2],"para":1,"start":0,"end":5,"notes":true,"before":"","match":"World","after":"\\nnext line"}]
        """))
    }

    func testMatchesKeepTheirPlaceForReplace() throws {
        let matches = try found()
        XCTAssertEqual(matches.map(\.id), [0, 1])
        XCTAssertEqual(matches[1].slide, 2)
        XCTAssertEqual(matches[1].number, 3)
        XCTAssertTrue(matches[1].notes)
        XCTAssertEqual(matches[0].at, try value(#"{"slide":0,"shape":4,"cell":null,"para":0,"start":6,"end":11}"#))
        XCTAssertTrue(SlideFind.matches(.null).isEmpty)
    }

    func testReplaceParams() throws {
        let matches = try found()
        let query = SlideFind.Query(text: "world", with: "", matchCase: true, wholeWords: false)
        XCTAssertEqual(SlideFind.params(query), ["text": .string("world"), "matchCase": .bool(true), "wholeWords": .bool(false)])
        let one = SlideFind.replace(query, at: matches[1])
        XCTAssertEqual(one["with"], .string(""), "an empty replacement deletes the text")
        XCTAssertEqual(one["at"], matches[1].at)
        XCTAssertNil(SlideFind.replace(query)["at"], "Replace All has no place")
    }

    func testTheRowLineEmphasisesTheMatch() throws {
        let matches = try found()
        let first = SlideFind.line(matches[0])
        XCTAssertEqual(first.text, "Hello world again")
        XCTAssertEqual(first.emphasis, 6..<11)
        let second = SlideFind.line(matches[1])
        XCTAssertEqual(second.emphasis, 0..<5)
        XCTAssertFalse(second.text.contains("\n"), "a row is one line")
        let attributed = SlideFind.attributed(matches[0])
        XCTAssertEqual(String(attributed.line[attributed.emphasis].characters), "world")
        XCTAssertEqual(String(attributed.line.characters), "Hello world again")
    }

    func testTheReplaceTargetAndTheRowMarkedAfterwards() throws {
        let matches = try found()
        XCTAssertEqual(SlideFind.target(matches, current: nil)?.id, 0, "the first one when no row is current")
        XCTAssertEqual(SlideFind.target(matches, current: 1)?.id, 1)
        XCTAssertEqual(SlideFind.target(matches, current: 9)?.id, 0)
        XCTAssertNil(SlideFind.target([], current: nil))
        XCTAssertEqual(SlideFind.currentAfterReplace(0, count: 1), 0)
        XCTAssertNil(SlideFind.currentAfterReplace(1, count: 1))
        XCTAssertNil(SlideFind.currentAfterReplace(nil, count: 3))
    }

    func testFindWords() throws {
        try requireEnglishStrings()
        let matches = try found()
        XCTAssertEqual(SlideFind.heading(matches[0]), "Slide 1")
        XCTAssertEqual(SlideFind.heading(matches[1]), "Slide 3 · Notes")
        XCTAssertEqual(SlideFind.count(0), "No matches")
        XCTAssertEqual(SlideFind.count(3), "3 matches")
        XCTAssertEqual(SlideFind.count(0, replaced: 4), "Replaced 4")
    }

    // MARK: Reuse Slides, Compare

    func testReuseListAndImportParams() throws {
        let slides = SlideReuse.slides(try value(#"{"slides":[{"index":0,"title":"Intro","hidden":false},{"index":1,"title":"","hidden":true}]}"#))
        XCTAssertEqual(slides, [SlideReuse.Slide(index: 0, title: "Intro", hidden: false), SlideReuse.Slide(index: 1, title: "", hidden: true)])
        XCTAssertEqual(slides.map(SlideReuse.label), ["1. Intro", "2."])
        XCTAssertTrue(SlideReuse.slides(.null).isEmpty)
        XCTAssertEqual(SlideReuse.importParams([2, 0], keepFormatting: true), ["slides": .array([.number(0), .number(2)]), "keepFormatting": .bool(true)])
        XCTAssertFalse(SlideReuse.tooLarge(10 * 1024 * 1024))
        XCTAssertTrue(SlideReuse.tooLarge(10 * 1024 * 1024 + 1))
        let params = SlideReuse.listParams(name: "a.pptx", bytes: Data([1, 2, 3]))
        XCTAssertEqual(params, ["name": .string("a.pptx"), "data": .string("AQID")])
        XCTAssertEqual(SlidePresentationFiles.ids, ["slide.reuse", "review.compare", "design.browseTheme"])
        XCTAssertFalse(SlidePresentationFiles.types.isEmpty)
    }

    func testCompareChangesAndParams() throws {
        let changes = SlideCompare.changes(try value("""
        {"changes":[{"kind":"inserted","slide":1,"number":2,"onlyIn":"file","revised":1,"details":[]},
                    {"kind":"changed","slide":0,"number":1,"revised":0,"details":["Title 1: a","Body: b","","Notes: c","more"]},
                    {"kind":"mystery","slide":3,"details":["x"]}]}
        """))
        XCTAssertEqual(changes.map(\.kind), [.inserted, .changed, .changed])
        XCTAssertEqual(changes.map(\.id), [0, 1, 2])
        XCTAssertEqual(changes[1].details, ["Title 1: a", "Body: b", "Notes: c"], "three lines at most, no empty ones")
        XCTAssertEqual(changes[2].number, 4, "the number falls back to the index")
        XCTAssertTrue(SlideCompare.changes(.null).isEmpty)
        XCTAssertEqual(SlideCompare.params(changes[1]), ["index": .number(1)])
        XCTAssertEqual(SlideCompare.params(nil), ["all": .bool(true)])
    }

    func testCompareWords() throws {
        try requireEnglishStrings()
        XCTAssertEqual([SlideCompare.Kind.inserted, .deleted, .changed].map(SlideCompare.words), ["Slide added", "Slide removed", "Slide changed"])
    }

    // MARK: Photo Album

    func testAlbumLimits() {
        XCTAssertEqual(SlideAlbum.admitted(Array(repeating: 1000, count: 30)), 24)
        XCTAssertEqual(SlideAlbum.admitted([1000, 1000], count: 23), 1)
        XCTAssertEqual(SlideAlbum.admitted([1000], count: 24), 0)
        let mb = 1024 * 1024
        XCTAssertEqual(SlideAlbum.admitted([4 * mb, 4 * mb, 4 * mb]), 2, "stops at the first photo past 10 MB")
        XCTAssertEqual(SlideAlbum.admitted([mb], bytes: 9 * mb), 1)
        XCTAssertEqual(SlideAlbum.admitted([mb + 1], bytes: 9 * mb), 0)
        XCTAssertEqual(SlideAlbum.size(fitting: CGSize(width: 3200, height: 1600)), CGSize(width: 1600, height: 800))
        XCTAssertEqual(SlideAlbum.size(fitting: CGSize(width: 800, height: 4000)), CGSize(width: 320, height: 1600))
        XCTAssertEqual(SlideAlbum.size(fitting: CGSize(width: 640, height: 480)), CGSize(width: 640, height: 480), "never larger than it was")
        XCTAssertEqual(SlideAlbum.size(fitting: CGSize(width: 0, height: 0)), CGSize(width: 1, height: 1))
    }

    func testAlbumParams() {
        let photo = SlideAlbum.Photo(name: "Photo 1.jpg", data: Data([1, 2, 3]))
        var options = SlideAlbum.Options()
        XCTAssertEqual(options.layout, .fit)
        let fit = SlideAlbum.params([photo], options)
        XCTAssertEqual(fit["pictures"], .array([.object(["name": .string("Photo 1.jpg"), "data": .string("AQID")])]))
        XCTAssertEqual(fit["layout"], .string("fit"))
        XCTAssertEqual(fit["frame"], .string("none"), "Fit to slide sends no frame")
        XCTAssertFalse(SlideAlbum.offersFrame(.fit))
        options.layout = .twoTitle; options.frame = .simple; options.captions = true; options.grayscale = true
        let framed = SlideAlbum.params([photo], options)
        XCTAssertEqual(framed["layout"], .string("2title"))
        XCTAssertEqual(framed["frame"], .string("simple"))
        XCTAssertEqual(framed["captions"], .bool(true))
        XCTAssertEqual(framed["grayscale"], .bool(true))
        XCTAssertEqual(SlideAlbum.Layout.allCases.map(\.rawValue), ["fit", "1", "2", "4", "1title", "2title", "4title"])
        XCTAssertEqual(SlideAlbum.Frame.allCases.map(\.rawValue), ["none", "rect", "rounded", "simple"])
    }

    func testAlbumWords() throws {
        try requireEnglishStrings()
        XCTAssertEqual(SlideAlbum.Layout.allCases.map { SlideAlbum.words($0) },
                       ["Fit to slide", "1 picture", "2 pictures", "4 pictures", "1 picture with title", "2 pictures with title", "4 pictures with title"])
        XCTAssertEqual(SlideAlbum.Frame.allCases.map { SlideAlbum.words($0) }, ["None", "Rectangle", "Rounded rectangle", "Simple frame, white"])
    }

    // MARK: Disabled reasons

    func testDisabledReasons() throws {
        let commands = try value("""
        [{"id":"master.insertPlaceholder","enabled":false,"disabled_reason":"Open one of the master's layouts to add a placeholder."},
         {"id":"guide.move","enabled":false,"disabled_reason":"Add a guide first."},
         {"id":"shape.fill","enabled":false,"disabled_reason":"Select a shape."},
         {"id":"edit.copy","enabled":true,"disabled_reason":"stale"},
         {"id":"edit.cut","enabled":false}]
        """)
        XCTAssertEqual(SlideDisabledReasons.reason("guide.move", in: commands), "Add a guide first.")
        XCTAssertEqual(SlideDisabledReasons.reason("edit.copy", in: commands), "", "an enabled command has none")
        XCTAssertEqual(SlideDisabledReasons.reason("edit.cut", in: commands), "")
        XCTAssertEqual(SlideDisabledReasons.reason("nowhere", in: commands), "")
        XCTAssertTrue(SlideDisabledReasons.known("Add a guide first."))
        XCTAssertFalse(SlideDisabledReasons.known("Select a shape."))
        XCTAssertEqual(SlideDisabledReasons.shown("Select a shape."), "Select a shape.", "an unknown reason stays as it is")
        XCTAssertEqual(SlideDisabledReasons.keys.count, 4)
        try requireEnglishStrings()
        for reason in SlideDisabledReasons.keys.keys { XCTAssertEqual(SlideDisabledReasons.shown(reason), reason) }
    }

    /// Each known reason has its own words in another language (the catalog holds them).
    func testTheKnownReasonsAreTranslated() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "es", ofType: "lproj"))
        let spanish = try XCTUnwrap(Bundle(path: path))
        for reason in SlideDisabledReasons.keys.keys {
            XCTAssertNotEqual(spanish.localizedString(forKey: reason, value: nil, table: nil), reason)
        }
    }

    // MARK: Guides

    func testTheDecksGuidesBecomeLinesOnTheSlide() throws {
        let guides = try value(#"[{"vertical":true,"pos":480.0},{"vertical":false,"pos":100},{"vertical":true,"pos":2000},{"vertical":false,"pos":-1},{"pos":"x"}]"#)
        let lines = SlideGuideLines.lines(guides, size: CGSize(width: 480, height: 270), scale: 0.5)
        XCTAssertEqual(lines, [SlideGuideLines.Line(from: CGPoint(x: 240, y: 0), to: CGPoint(x: 240, y: 270)),
                               SlideGuideLines.Line(from: CGPoint(x: 0, y: 50), to: CGPoint(x: 480, y: 50))], "guides off the slide are left out")
        XCTAssertTrue(SlideGuideLines.lines(.null, size: CGSize(width: 480, height: 270), scale: 0.5).isEmpty)
    }

    // MARK: Entries of several commands

    func testAToolsEntriesComeFromAllItsCommandsInCatalogOrder() throws {
        let catalog = try value("""
        {"controls":[{"id":"guide.add","label":"Add Vertical Guide","group":"Guides"},{"id":"guide.move","label":"Move Guide","group":"Guides"},
                     {"id":"guide.add","label":"Add Horizontal Guide","group":"Guides"},{"id":"other.thing","label":"Other","group":"Guides"},
                     {"id":"guide.delete","label":"Delete Guide","group":"Guides"}]}
        """)
        let entries = SlideMoreTools.entries(for: ["guide.delete", "guide.add", "guide.move"], in: catalog)
        XCTAssertEqual(entries.map(\.command), ["guide.add", "guide.move", "guide.add", "guide.delete"])
        XCTAssertEqual(Set(entries.map(\.index)).count, 4)
    }
}
