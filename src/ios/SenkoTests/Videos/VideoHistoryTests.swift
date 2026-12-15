import XCTest
@testable import Senko

/// Videos History (V4): the engine's step labels shown in the editor's words (src/shared/videos/ui/history-labels.json),
/// the rows the list shows, and a row's tap: one `historyJump` host op, after a title being typed is written, never while
/// the editor is busy, recording or locked, and never for the row that is already current. The engine is a recorder
/// (`VideosModel.previewCalls`).
@MainActor
final class VideoHistoryTests: XCTestCase {
    private var steps: [(id: String, params: [String: VideoJSON])] = []
    private let target = VideoTitleTarget(clip: 7, layer: 0)

    /// The fixture's title clip (its text layer is effect 2) and two splits in History.
    private static let snapshot: VideoJSON = .object([
        "revision": .integer(3),
        "history": .object(["past": .array([.string("Add Edit"), .string("Apply Cross Dissolve")]), "redo": .array([.string("Razor")])]),
        "effects": .array([.object(["id": .string("cross_dissolve"), "name": .string("Cross Dissolve")])]),
        "sequence": .object([
            "playhead": .integer(0), "durationFrames": .integer(144), "selection": .array([.integer(7)]),
            "settings": .object(["width": .integer(1280), "height": .integer(720), "frame_rate": .object(["num": .integer(24), "den": .integer(1)])]),
            "video": .array([.object(["items": .array([.object([
                "clip": .integer(7), "durationFrames": .integer(48),
                "effects": .array([.object(["effect": .string("motion")]), .object(["effect": .string("opacity")]),
                                   .object(["effect": .string("graphic_text"),
                                            "params": .object(["text": .object(["value": .string("Senko")])])])])])])])])])])

    private func makeModel() -> VideosModel {
        steps = []
        let model = VideosModel()
        model.previewCalls = VideoPreviewCalls(overlays: { _ in .null }, run: { [weak self] in self?.steps += $0 })
        model.snapshot = Self.snapshot
        model.open = true
        return model
    }

    // MARK: Labels

    /// VideoHistoryLabelTable mirrors the shared JSON entry for entry (Android reads the JSON itself).
    func testHistoryLabelsMatchSharedJSON() throws {
        let json = try SlidesSharedCases.json("shared/videos/ui/history-labels.json")
        guard case .object(let labels) = json["labels"] else { return XCTFail("history-labels.json has no labels") }
        XCTAssertFalse(labels.isEmpty)
        XCTAssertEqual(Set(labels.keys), Set(VideoHistoryLabelTable.labels.keys))
        for (engine, display) in labels {
            XCTAssertEqual(VideoHistoryLabelTable.labels[engine], display.text, engine)
        }
        let patterns = json["patterns"].array.map {
            VideoHistoryLabels.Pattern(prefix: $0["prefix"].text, format: $0["format"].text, effect: $0["effect"] == .bool(true))
        }
        XCTAssertEqual(patterns, VideoHistoryLabelTable.patterns)
        for prefix in ["Apply ", "Import ", "New ", "Add Track Effect "] {
            XCTAssertTrue(patterns.contains { $0.prefix == prefix }, prefix)
        }
        // The steps a phone edit makes read in the editor's words.
        XCTAssertEqual(VideoHistoryLabels.display("Add Edit"), "Split")
        XCTAssertEqual(VideoHistoryLabels.display("Ripple Delete"), "Ripple delete")
    }

    /// A History row is an edit: "Link" and "Group" read as verbs under their own keys (the app's plain "Link" is a web
    /// link, "Group" a noun), and a format takes its argument in the locale's word order.
    func testHistoryLabelsReadAsEditsInGerman() throws {
        let de = try XCTUnwrap(Bundle.main.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)))
        XCTAssertEqual(VideoHistoryLabels.display("Link", bundle: de), "Verknüpfen")
        XCTAssertEqual(VideoHistoryLabels.display("Group", bundle: de), "Gruppieren")
        XCTAssertEqual(VideoHistoryLabels.display("Extract", bundle: de), "Extrahieren")
        XCTAssertEqual(VideoHistoryLabels.display("Slide", bundle: de), "Schieben")
        XCTAssertEqual(VideoHistoryLabels.display("Add Edit", bundle: de), "Trennen")
        XCTAssertEqual(VideoHistoryLabels.display("Mark In", bundle: de), "In-Punkt setzen")
        XCTAssertEqual(VideoHistoryLabels.display("Clear In and Out", bundle: de), "In- und Out-Punkt löschen")
        XCTAssertEqual(VideoHistoryLabels.display("Import beach_day.mov", bundle: de), "beach_day.mov importieren")
        XCTAssertEqual(de.localizedString(forKey: "Opened", value: nil, table: nil), "Geöffnet")
    }

    /// An effect id or name after a pattern's prefix shows as the app names that effect (sentence case, translated under
    /// its catalog key); an id resolves through the project's effect list first.
    func testPatternLabelShowsEffectName() {
        let effects = ["cross_dissolve": "Cross Dissolve", "gaussian_blur": "Gaussian Blur"]
        XCTAssertEqual(VideoHistoryLabels.display("Apply cross_dissolve", effects: effects), "Apply Cross dissolve")
        XCTAssertEqual(VideoHistoryLabels.display("Apply Cross Dissolve", effects: effects), "Apply Cross dissolve")
        XCTAssertEqual(VideoHistoryLabels.display("Apply Cross Dissolve"), "Apply Cross dissolve", "by name, through the effect catalog")
        XCTAssertEqual(VideoHistoryLabels.display("Apply x_fade", effects: ["x_fade": "Cross Dissolve"]), "Apply Cross dissolve")
        XCTAssertEqual(VideoHistoryLabels.display("Edit gaussian_blur", effects: effects), "Edit Gaussian blur")
        // Not an effect: the argument stays as it was.
        XCTAssertEqual(VideoHistoryLabels.display("Import beach_day.mov", effects: effects), "Import beach_day.mov")
        XCTAssertEqual(VideoHistoryLabels.display("Apply Preset Warm Night", effects: effects), "Apply Preset Warm Night")
        // A snake_case argument that is no catalog id is not turned into an effect name.
        XCTAssertEqual(VideoHistoryLabels.display("Edit my_preset", effects: effects), "Edit my_preset")
        XCTAssertEqual(VideoHistoryLabels.display("Apply warm_look", effects: effects), "Apply warm_look")
        XCTAssertEqual(VideoHistoryLabels.display("Apply cross_dissolve"), "Apply cross_dissolve", "an id resolves only through the catalog")
        // A % in the argument is text, not a format.
        XCTAssertEqual(VideoHistoryLabels.display("Import 100%_final %@.mov"), "Import 100%_final %@.mov")
    }

    func testUnknownLabelShowsVerbatim() {
        XCTAssertEqual(VideoHistoryLabels.display("Frobnicate Timeline"), "Frobnicate Timeline")
        XCTAssertEqual(VideoHistoryLabels.display("Apply "), "Apply ", "a prefix with nothing after it is not a pattern")
        XCTAssertEqual(VideoHistoryLabels.display(""), "")
    }

    /// The rows: "Opened" first, the past steps, the current one last of them, then the redo steps.
    func testHistoryRowsFromSnapshot() {
        let rows = makeModel().historyRows
        XCTAssertEqual(rows.map(\.label), ["Opened", "Split", "Apply Cross dissolve", "Split"])
        XCTAssertEqual(rows.map(\.state), [.past, .past, .current, .redo])
        XCTAssertEqual(rows.map(\.index), [0, 1, 2, 3])
        XCTAssertTrue(rows[0].isBase)
    }

    /// Ask Senko's step ("Senko Edit", VideosAsk.editLabel) is listed in history-labels.json's top-level `senko` list
    /// (each entry a label of its own): its row reads "Senko edit" and shows the Senko mark (`EditorHistoryRow.senko`);
    /// every other row keeps its dot.
    func testSenkoRowsShowTheMark() throws {
        let json = try SlidesSharedCases.json("shared/videos/ui/history-labels.json")
        let listed = json["senko"].array.map(\.text)
        XCTAssertEqual(listed, [VideosAsk.editLabel])
        XCTAssertEqual(VideoHistoryLabelTable.senko, Set(listed))
        guard case .object(let labels) = json["labels"] else { return XCTFail("history-labels.json has no labels") }
        for label in listed { XCTAssertNotNil(labels[label], "\(label) has a display string") }
        XCTAssertEqual(VideoHistoryLabels.display(VideosAsk.editLabel), "Senko edit")

        let model = makeModel()
        model.snapshot = .object(["history": .object(["past": .array([.string("Add Edit"), .string("Senko Edit")]),
                                                      "redo": .array([.string("Senko Edit")])])])
        let rows = model.historyRows
        XCTAssertEqual(rows.map(\.label), ["Opened", "Split", "Senko edit", "Senko edit"])
        XCTAssertEqual(rows.map(\.senko), [false, false, true, true])
    }

    // MARK: Jump

    /// A title being typed is written first (it is a step of its own, as Undo treats it), then the jump goes out.
    func testJumpSettlesTypingFirst() {
        let model = makeModel()
        model.beginTitleTyping(target, text: "Senko", inline: true)
        model.typeTitle("Hello")
        model.jumpHistory(to: 0)
        XCTAssertEqual(steps.map(\.id), ["graphics.setText", VideosModel.historyJumpOp], "the text goes before the jump")
        XCTAssertEqual(steps.first?.params["text"], .string("Hello"))
        XCTAssertEqual(steps.last?.params["index"], .integer(0))
        XCTAssertNil(model.titleEditing, "the session ended")
    }

    /// The current row is where the project already is (a jump would only cost a revision); a row past the end is no row.
    func testJumpOnCurrentRowSendsNothing() {
        let model = makeModel()
        model.jumpHistory(to: 2)
        model.jumpHistory(to: 4)
        model.jumpHistory(to: -1)
        XCTAssertTrue(steps.isEmpty, "\(steps.map(\.id))")
        model.jumpHistory(to: 3)
        XCTAssertEqual(steps.map(\.id), [VideosModel.historyJumpOp], "a redo row jumps")
        XCTAssertEqual(steps.first?.params["index"], .integer(3))
    }

    func testJumpRefusedWhileBusy() {
        let model = makeModel()
        model.busy = true
        model.jumpHistory(to: 0)
        model.busy = false
        model.recordingSince = Date()
        model.jumpHistory(to: 0)
        model.recordingSince = nil
        model.clipActionPending = true
        model.jumpHistory(to: 0)
        model.clipActionPending = false
        model.open = false
        model.jumpHistory(to: 0)
        XCTAssertTrue(steps.isEmpty, "\(steps.map(\.id))")
        XCTAssertTrue(model.historyLocked)
        model.open = true
        XCTAssertFalse(model.historyLocked)
        model.jumpHistory(to: 0)
        XCTAssertEqual(steps.map(\.id), [VideosModel.historyJumpOp], "free again: the jump goes out")
    }
}
