import XCTest
@testable import Senko

/// The catalog-name table on iOS (spec §6; S4 Tasks 4–5): every controls.json entry, group and field is named as
/// src/shared/decks/ui/command-names.json says in the long and CJK languages; entries sharing a command id keep their own
/// names; a name the table doesn't know shows its English; the names follow the app's language; More Tools finds both
/// words. Android twin: SlideCatalogNamesTest.kt.
@MainActor
final class SlideCatalogNamesTests: XCTestCase {
    private var hosting: SlidesHosting!
    override func setUp() async throws { hosting = SlidesHosting(); try await hosting.waitForScene() }
    override func tearDown() async throws { await hosting.tearDown() }

    private func loadControls() throws -> [DeckValue] { try SlidesSharedCases.json("shared/core/decks/engine/controls.json")["controls"].array }
    private func loadTable() throws -> DeckValue { try SlidesSharedCases.json("shared/decks/ui/command-names.json") }
    private func loadCatalog() throws -> DeckValue { .object(["controls": .array(try loadControls())]) }

    /// Runs `body` with the app in `language` (the in-app language override), then puts the language back.
    private func inLanguage(_ language: String, _ body: () throws -> Void) throws {
        let saved = Bundle.main.languageBundle
        defer { Bundle.main.languageBundle = saved }
        let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
        Bundle.main.languageBundle = try XCTUnwrap(Bundle(path: path))
        try body()
    }

    func testTheTableIsInTheApp() {
        XCTAssertTrue(SlideCatalogNames.knows("Cut"), "SlidesCatalog.strings is bundled")
        XCTAssertFalse(SlideCatalogNames.knows("A Brand New Command"))
    }

    func testEveryCommandGroupAndFieldIsNamedAsTheTableSays() throws {
        let rows = try loadTable()["commands"].array, controls = try loadControls(), table = try loadTable()
        XCTAssertEqual(rows.count, controls.count, "one row per catalog entry")
        for language in ["de", "ru", "ja"] {
            try inLanguage(language) {
                for (row, control) in zip(rows, controls) {
                    XCTAssertEqual(row["command"].text, control["id"].text)
                    XCTAssertEqual(SlideMoreTools.label(control), row[language].text, "\(language): \(control["id"].text) \(control["label"].text)")
                    for field in control["fields"].array {
                        XCTAssertEqual(SlideCatalogNames.word(field["label"].text), table["fields"][field["label"].text][language].text,
                                       "\(language): field \(field["label"].text)")
                    }
                }
                for group in Set(controls.map { $0["group"].text }) {
                    XCTAssertEqual(SlideCatalogNames.word(group), table["groups"][group][language].text, "\(language): group \(group)")
                }
            }
        }
    }

    /// Review Focus 1: `shape.fill` has six catalog entries; each row shows its own name, not the first one's.
    func testRepeatedCommandIdsKeepTheirOwnNames() throws {
        let catalog = try loadCatalog()
        try inLanguage("de") {
            let fills = SlideMoreTools.entries(for: "shape.fill", in: catalog)
            XCTAssertEqual(fills.count, 6)
            XCTAssertEqual(Set(fills.map(\.label)).count, 6, "six names: \(fills.map(\.label))")
            XCTAssertEqual(Set(fills.map(\.english)), ["Solid fill", "Fill transparency", "No fill", "Gradient fill", "Pattern fill", "Reset fill"])
        }
    }

    /// Review Focus 2: a name the table doesn't know shows its English (a newer engine's label, a deck's own name).
    func testAnUnknownNameShowsItsEnglish() throws {
        try inLanguage("de") {
            XCTAssertEqual(SlideCatalogNames.word("A Brand New Command"), "A Brand New Command")
            XCTAssertEqual(SlideCatalogNames.word(""), "")
            XCTAssertEqual(SlideCatalogNames.command(.object(["id": .string("x.new"), "label": .string("Brand New")])), "Brand New")
        }
    }

    /// Review Focus 3: the names follow the app's language, not the device's, and come back with it.
    func testTheNamesFollowTheAppLanguage() throws {
        let cut = try XCTUnwrap(try loadControls().first { $0["id"].text == "edit.cut" })
        let german = try loadTable()["commands"].array.first { $0["command"].text == "edit.cut" }?["de"].text
        try inLanguage("en") { XCTAssertEqual(SlideMoreTools.label(cut), "Cut") }
        try inLanguage("de") { XCTAssertEqual(SlideMoreTools.label(cut), german) }
        try inLanguage("en") { XCTAssertEqual(SlideMoreTools.label(cut), "Cut", "back to English") }
    }

    /// Ruling 7: More Tools finds a tool by its shown name, its shown group and its English name.
    func testSearchFindsTheShownAndTheEnglishName() throws {
        let catalog = try loadCatalog(), table = try loadTable()
        try inLanguage("de") {
            let german = try XCTUnwrap(table["commands"].array.first { $0["command"].text == "edit.cut" }?["de"].text)
            func found(_ search: String) -> Bool {
                SlideMoreTools.sections(catalog, search: search).flatMap(\.entries).contains { $0.command == "edit.cut" }
            }
            XCTAssertTrue(found(german), "the German name")
            XCTAssertTrue(found("Cut"), "the English name")
            XCTAssertTrue(found(table["groups"]["Clipboard"]["de"].text), "the German group")
        }
    }

    /// Every engine gallery label and section the ribbon shows has its name (the real engine's ui.catalog), and every
    /// choice option of controls.json is in the table.
    func testEveryOptionAndGalleryLabelIsNamed() async throws {
        let model = try await hosting.model()
        let galleries = try XCTUnwrap(model.snapshot?.catalog["galleries"])
        var missing: [String] = []
        for (gallery, fields) in [("shapes", ["label", "category"]), ("transitions", ["label", "category"]), ("animations", ["label"]), ("tableStyles", ["label"])] {
            for entry in galleries[gallery].array {
                for field in fields where !entry[field].text.isEmpty && !SlideCatalogNames.knows(entry[field].text) { missing.append("\(gallery).\(field): \(entry[field].text)") }
            }
        }
        // Each transition's and animation's own options (the forms' Options field).
        for gallery in ["transitions", "animations"] {
            for entry in galleries[gallery].array {
                for option in entry["options"].array where !SlideCatalogNames.knows("option:" + option.text) { missing.append("\(gallery) option: \(option.text)") }
            }
        }
        for control in try loadControls() {
            for field in control["fields"].array {
                for option in field["options"].array where !SlideCatalogNames.knows("option:" + option.text) { missing.append("option: \(option.text)") }
            }
        }
        XCTAssertEqual(missing, [])
    }

    /// Review Focus 2 for options: a token the table doesn't know is spelled out; a known one reads the table's English.
    func testAnUnknownOptionIsSpelledOut() throws {
        try inLanguage("de") { XCTAssertEqual(SlideCatalogNames.option("noSuchToken"), "No Such Token") }
        try inLanguage("en") { XCTAssertEqual(SlideCatalogNames.option("sng"), "Single", "the table's English, not a guess") }
    }

    /// Ruling 8: the option words are the table's, the same on Android (sng was "Single" on iOS and "sng" on Android).
    func testOptionsAreTranslated() throws {
        let table = try loadTable()
        try inLanguage("ja") { XCTAssertEqual(SlideCatalogNames.option("sng"), table["options"]["sng"]["ja"].text) }
    }

    /// An effect option reads naturally in English and is translated (review fix: "Horz In" was neither).
    func testEffectOptionsAreNamed() throws {
        let table = try loadTable()
        try inLanguage("en") { XCTAssertEqual(SlideCatalogNames.option("horzIn"), "Horizontal In") }
        try inLanguage("de") { XCTAssertEqual(SlideCatalogNames.option("counterClockwise"), table["options"]["counterClockwise"]["de"].text) }
    }

    /// The "Cut" transition has its own word (de "Schnitt"); the clipboard's Cut keeps its own.
    func testTheCutTransitionIsNotTheClipboardsCut() throws {
        let table = try loadTable()
        let transition = table["galleries"]["transitions"]["Cut (transition)"]["de"].text
        XCTAssertFalse(transition.isEmpty)
        let clipboard = try XCTUnwrap(table["commands"].array.first { $0["command"].text == "edit.cut" }?["de"].text)
        XCTAssertNotEqual(transition, clipboard)
        let catalog: DeckValue = .object(["galleries": .object(["transitions": .array([
            .object(["id": .string("cut"), "label": .string("Cut"), "category": .string("Subtle")])])])])
        try inLanguage("de") {
            XCTAssertEqual(SlideCatalogNames.word("Cut", context: "transition"), transition)
            XCTAssertEqual(SlideCatalogNames.word("Cut"), clipboard, "existing rows keep their word")
            XCTAssertEqual(SlideGallery.tiles(.transitions, catalog: catalog).first?.label, transition)
            XCTAssertEqual(SlideCatalogNames.word("Fade", context: "transition"), SlideCatalogNames.word("Fade"), "no context key: the plain word")
        }
        try inLanguage("en") { XCTAssertEqual(SlideGallery.tiles(.transitions, catalog: catalog).first?.label, "Cut") }
    }

    func testATokenIsSpelledOutAsOnAndroid() {
        XCTAssertEqual(SlideCatalogNames.spelled("bentConnector3"), "Bent Connector3")
        XCTAssertEqual(SlideCatalogNames.spelled("afterPrevious"), "After Previous")
        XCTAssertEqual(SlideCatalogNames.spelled("35mm Slides"), "35mm Slides")
    }
}
