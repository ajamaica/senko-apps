import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// More Tools (spec §4.4): the catalog list restyled with Office sections, opened on the asking tab's group; the typed
/// form's colour field is swatches + Custom… (no raw hex up front).
@MainActor
final class SlidesMoreToolsTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    func testItOpensOnTheTabsGroup() async throws {
        let model = try await hosting.model()
        let window = hosting.host(SlidesMoreTools(model: model, group: "Transitions"), width: 393, height: 852)
        hosting.settle(window, turns: 16)
        let catalog = try XCTUnwrap(model.snapshot?.catalog)
        let transition = try XCTUnwrap(SlideMoreTools.entries(for: "transition.set", in: catalog).first)
        let row = try XCTUnwrap(hosting.element(transition.id, in: window), "the Transitions section is in view")
        XCTAssertTrue(window.bounds.intersects(row.accessibilityFrame))
        XCTAssertNotNil(hosting.element("slides.moretools.search", in: window))
        XCTAssertNotNil(hosting.element("slides.moretools", in: window))
    }

    /// S4 critique #11: a chevron only on rows that open a form (Cut and Copy run at once), and rows are Docs-tight: a
    /// 44-point target without the inset list's extra padding.
    func testChevronsOnlyOnFormsAndTightRows() async throws {
        let model = try await hosting.model()
        let catalog = try XCTUnwrap(model.snapshot?.catalog)
        let cut = try XCTUnwrap(SlideMoreTools.entries(for: "edit.cut", in: catalog).first)
        XCTAssertFalse(SlideMoreTools.showsChevron(SlideMoreTools.control(cut, in: catalog)))
        let transition = try XCTUnwrap(SlideMoreTools.entries(for: "transition.set", in: catalog).first)
        XCTAssertTrue(SlideMoreTools.showsChevron(SlideMoreTools.control(transition, in: catalog)))
        let window = hosting.host(SlidesMoreTools(model: model, group: "Clipboard"), width: 393, height: 852)
        hosting.settle(window, turns: 16)
        let row = try XCTUnwrap(hosting.element(cut.id, in: window)).accessibilityFrame
        XCTAssertGreaterThanOrEqual(row.height, 44 - 0.5)
        XCTAssertLessThanOrEqual(row.height, 48, "no padding beyond the target")
    }

    func testTheColourFieldIsSwatchesThenCustom() async throws {
        let model = try await hosting.model(textBox: true)
        let catalog = try XCTUnwrap(model.snapshot?.catalog)
        let solid = try XCTUnwrap(SlideMoreTools.entries(for: "shape.fill", in: catalog).first { $0.label == "Solid fill" })
        let window = hosting.host(DeckControlForm(model: model, control: SlideMoreTools.control(solid, in: catalog)), width: 393, height: 852)
        hosting.settle(window, turns: 16)
        let ids = hosting.ids(in: window)
        for id in ["slides.form", "slides.form.apply", "slides.form.cancel", "slides.form.color.swatches", "slides.form.color.C00000", "slides.form.color.accent1", "slides.form.color.custom"] {
            XCTAssertTrue(ids.contains(id), id)
        }
        XCTAssertFalse(ids.contains("slides.form.color.code"), "the code field is under Custom…")
    }

    /// VoiceOver reads a swatch's colour name, an accent "Accent N"; the hex code stays in the identifier only.
    func testSwatchesAreLabelledByTheirColourName() async throws {
        let window = hosting.host(ColorFieldHost(value: .string("#000000")), width: 393, height: 852)
        hosting.settle(window, turns: 16)
        let red = try XCTUnwrap(hosting.element("slides.form.color.C00000", in: window))
        XCTAssertEqual(red.accessibilityLabel, "Red")
        XCTAssertEqual(hosting.element("slides.form.color.FFFFFF", in: window)?.accessibilityLabel, "White")
        XCTAssertEqual(hosting.element("slides.form.color.accent1", in: window)?.accessibilityLabel, "Accent 1")
    }

    /// A Custom… pick (`#RRGGBBAA`) or a lower-case code ticks its swatch; accents compare case-insensitively.
    func testAnEightDigitLowerCaseCodeTicksItsSwatch() async throws {
        XCTAssertTrue(SlidesColorField.selects(.string("#c00000ff"), hex: "C00000"))
        XCTAssertTrue(SlidesColorField.selects(.string("#C00000"), hex: "C00000"))
        XCTAssertFalse(SlidesColorField.selects(.string("#C0000"), hex: "C00000"))
        XCTAssertFalse(SlidesColorField.selects(.string("C00000"), hex: "C00000"), "a code needs its #")
        XCTAssertTrue(SlidesColorField.selects(.string("#c00000"), hex: "C00000"))
        XCTAssertTrue(SlidesColorField.selects(.string("#C0000080"), hex: "C00000"))
        for value in ["#C00000F", "#C000001", "#C00000junk", "#C0000000", "#C00000FFF", "", "accent1", "#4472C4", "#C0000G"] {
            XCTAssertFalse(SlidesColorField.selects(.string(value), hex: "C00000"), "\(value) picks no swatch (whole code only, alpha 00 is none)")
        }
        XCTAssertTrue(SlidesColorField.selects(.string("Accent2"), accent: 2))
        let window = hosting.host(ColorFieldHost(value: .string("#c00000ff")), width: 393, height: 852)
        hosting.settle(window, turns: 16)
        let red = try XCTUnwrap(hosting.element("slides.form.color.C00000", in: window))
        XCTAssertTrue(red.accessibilityTraits.contains(.selected))
        let white = try XCTUnwrap(hosting.element("slides.form.color.FFFFFF", in: window))
        XCTAssertFalse(white.accessibilityTraits.contains(.selected))
    }

    /// A field-less entry runs at once; when the engine refuses it, the sheet shows the error (the editor's banner
    /// is under the sheet). "Regroup" is enabled on a new deck and fails: nothing to regroup.
    func testAFailingOneShotEntryShowsItsErrorInTheSheet() async throws {
        let model = try await hosting.model()
        let catalog = try XCTUnwrap(model.snapshot?.catalog)
        let regroup = try XCTUnwrap(SlideMoreTools.entries(for: "arrange.regroup", in: catalog).first)
        XCTAssertFalse(SlideMoreTools.needsForm(SlideMoreTools.control(regroup, in: catalog)))
        XCTAssertTrue(model.enabled("arrange.regroup"))
        let window = hosting.host(SlidesMoreTools(model: model, group: regroup.group), width: 393, height: 852)
        hosting.settle(window, turns: 16)
        XCTAssertNil(hosting.element("slides.moretools.error", in: window))
        let row = try XCTUnwrap(hosting.element(regroup.id, in: window))
        XCTAssertTrue(row.accessibilityActivate())
        var banner: NSObject?
        for _ in 0..<100 where banner == nil {
            try await Task.sleep(for: .milliseconds(50))
            hosting.settle(window, turns: 1)
            banner = hosting.element("slides.moretools.error", in: window)
        }
        let shown = try XCTUnwrap(banner, "the failure shows in the sheet")
        XCTAssertTrue(shown.accessibilityLabel?.contains("nothing to regroup") ?? false, shown.accessibilityLabel ?? "")
        XCTAssertNotNil(hosting.element("slides.moretools", in: window), "the sheet stays open")
        XCTAssertNil(hosting.element("slides.moretools.busy", in: window), "no progress once the command is done")
        XCTAssertNotNil(model.error)
        XCTAssertTrue(try XCTUnwrap(hosting.element("slides.moretools.error.dismiss", in: window)).accessibilityActivate())
        hosting.settle(window, turns: 4)
        XCTAssertNil(hosting.element("slides.moretools.error", in: window), "Dismiss hides the banner")
        XCTAssertNil(model.error, "Dismiss clears this screen's failure from the model")
    }

    /// SlidesOneShot (Android twin: SlidesMoreToolsRulesTest): a busy tap runs nothing and reports nothing; a run
    /// reports its error or success; Dismiss clears the model's error only while it is still the shown failure.
    func testTheOneShotRule() async {
        var ran = 0
        let skipped = await SlidesOneShot.run(busy: true, error: { "stale" }) { ran += 1 }
        XCTAssertEqual(skipped, .skipped)
        XCTAssertEqual(ran, 0, "busy: the model would drop it, so nothing runs")
        let failed = await SlidesOneShot.run(busy: false, error: { "Nothing to regroup" }) { ran += 1 }
        XCTAssertEqual(failed, .failed("Nothing to regroup"))
        let succeeded = await SlidesOneShot.run(busy: false, error: { nil }) { ran += 1 }
        XCTAssertEqual(succeeded, .succeeded)
        XCTAssertEqual(ran, 2)
        XCTAssertNil(SlidesOneShot.errorAfterDismiss("Unknown command", shown: "Unknown command"))
        XCTAssertEqual(SlidesOneShot.errorAfterDismiss("Disk full", shown: "Unknown command"), "Disk full", "a newer error from elsewhere stays")
        XCTAssertNil(SlidesOneShot.errorAfterDismiss(nil, shown: "Unknown command"))
    }

    /// A non-object catalog entry keeps its index but is blank: it gets no row and no empty-name section.
    func testBlankCatalogEntriesAreLeftOut() {
        let catalog = DeckValue.object(["controls": .array([
            .object(["id": .string("shape.fill"), "label": .string("Solid fill"), "group": .string("Fill and line")]),
            .string("stray"),
            .object(["id": .string("transition.set"), "label": .string("Transition"), "group": .string("Transitions")]),
        ])])
        let sections = SlideMoreTools.sections(catalog, search: "")
        XCTAssertEqual(sections.map(\.group), ["Fill and line", "Transitions"])
        XCTAssertEqual(sections.flatMap(\.entries).map(\.index), [0, 2], "indices stay the catalog's")
    }
}

/// Hosts SlidesColorField in a Form with its own value and focus state.
private struct ColorFieldHost: View {
    @State var value: DeckValue
    @State private var color = Color.red
    @FocusState private var keyboard: Bool

    var body: some View {
        Form { Section { SlidesColorField(value: $value, label: "Fill", color: $color, keyboard: $keyboard) } }
    }
}
