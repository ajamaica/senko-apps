import XCTest
@testable import Senko

/// SlideRibbon and SlideMoreTools against src/shared/decks/ui/ribbon-cases.json and controls.json (spec §7: fit at
/// 1280/960/884/600, every ribbon command exists, every catalog command reachable). Android twin: SlideRibbonTest.kt.
final class SlideRibbonTests: XCTestCase {
    /// Walks up from this file to the directory holding `src/<path>`.
    private func json(_ path: String, file: StaticString = #filePath) throws -> DeckValue {
        var dir = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
        while dir.path != "/" {
            let candidate = dir.appendingPathComponent("src/" + path)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return try JSONDecoder().decode(DeckValue.self, from: Data(contentsOf: candidate))
            }
            dir = dir.deletingLastPathComponent()
        }
        throw NSError(domain: "SlideRibbonTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "src/\(path) not found above \(file)"])
    }
    private func cases() throws -> DeckValue { try json("shared/decks/ui/ribbon-cases.json") }
    private func catalog() throws -> DeckValue { try json("shared/core/decks/engine/controls.json") }

    private func actionString(_ action: SlideRibbon.Action) -> String {
        switch action {
        case .swatch(let kind): "swatch:" + kind.rawValue
        case .gallery(let gallery): "gallery:" + gallery.rawValue
        default: String(describing: action)
        }
    }

    /// S4 critique #20: Slides' disabled controls dim less than Docs' 0.4, and every Slides face uses that one value.
    func testDisabledToolsAreLiftedAndUseOneValue() throws {
        XCTAssertGreaterThan(SlideRibbon.disabledOpacity, 0.4)
        XCTAssertLessThan(SlideRibbon.disabledOpacity, 0.7, "still reads as off")
        var dir = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent()
        while dir.path != "/", !FileManager.default.fileExists(atPath: dir.appendingPathComponent("src/ios/Decks").path) { dir = dir.deletingLastPathComponent() }
        let controls = try String(contentsOf: dir.appendingPathComponent("src/ios/Decks/UI/Office/SlidesControls.swift"), encoding: .utf8)
        XCTAssertFalse(controls.contains(".opacity(enabled ? 1 : 0.4)"))
        let shared = controls.components(separatedBy: "OfficeFormatControls.toggleButton(").dropFirst()
        XCTAssertEqual(shared.filter { $0.prefix(400).contains("disabledOpacity: SlideRibbon.disabledOpacity") || $0.prefix(400).contains("enabled: true") }.count, shared.count,
                       "every shared button Slides draws takes Slides' disabled look")
    }

    /// S4 critique #22: the shared cases say how wide a labelled tile is and how far each platform widens it: iOS keeps
    /// 72 pt and fits long words by its caption box. Android twin: labelledTileWidthsMatchTheSharedCases.
    func testTheLabelledTileWidthsMatchTheSharedCases() throws {
        let tile = try cases()["labelledTile"]
        XCTAssertEqual(tile["width"].number, SlideRibbon.labelled)
        XCTAssertEqual(tile["maxWidth"]["ios"].number, SlideRibbon.labelled)
    }

    func testTheTableMatchesTheSharedCases() throws {
        let c = try cases()
        XCTAssertEqual(SlideRibbon.tabs.map(\.tab.rawValue), c["tabs"].array.map { $0["tab"].text })
        for entry in c["tabs"].array {
            let tab = try XCTUnwrap(SlideRibbon.Tab(rawValue: entry["tab"].text))
            let expected = entry["groups"].array
            let groups = SlideRibbon.tabs.first { $0.tab == tab }!.groups
            XCTAssertEqual(groups.map(\.group.rawValue), expected.map { $0["group"].text }, "\(tab) groups")
            XCTAssertEqual(groups.map { $0.tools.map(\.rawValue) }, expected.map { $0["tools"].array.map(\.text) }, "\(tab) tools")
            for tools in groups.map(\.tools) { XCTAssertEqual(Set(tools).count, tools.count, "\(tab): a tool once per group") }
        }
        XCTAssertEqual(Set(SlideRibbon.Tool.allCases.map(\.rawValue)), Set(c["tools"].objectKeys), "every tool, no more")
        for tool in SlideRibbon.Tool.allCases {
            let spec = c["tools"][tool.rawValue]
            XCTAssertEqual(tool.width, spec["width"].number, "\(tool) width")
            XCTAssertEqual(tool.commands, spec["commands"].array.map(\.text), "\(tool) commands")
            XCTAssertEqual(tool.native, spec["native"].array.map(\.text), "\(tool) native")
            XCTAssertEqual(actionString(tool.action), spec["action"].text, "\(tool) action")
            XCTAssertEqual(tool.id, "slides.ribbon." + tool.rawValue)
        }
        for tab in SlidesFormatTab.allCases {
            XCTAssertEqual(SlideRibbon.phoneRows(tab).map { $0.map(\.rawValue) }, c["phone"][tab.rawValue].array.map { $0.array.map(\.text) }, "\(tab)")
        }
        XCTAssertEqual(SlideRibbon.insertGrid.map(\.rawValue), c["insertGrid"].array.map(\.text))
        XCTAssertEqual(SlideRibbon.phoneMenu.map(\.rawValue), c["phoneMenu"].array.map(\.text))
        XCTAssertEqual(SlideRibbon.arrangeItems.map(\.id), c["arrangeItems"].array.map { $0["id"].text })
        XCTAssertEqual(SlideRibbon.arrangeItems.map(\.command), c["arrangeItems"].array.map { $0["command"].text })
        XCTAssertEqual(SlideRibbon.nativeIDs, Set(c["native"].array.map(\.text)))
        for tab in SlideRibbon.Tab.allCases {
            XCTAssertEqual(SlideRibbon.moreToolsGroup(tab), c["moreToolsGroup"]["ribbon"][tab.rawValue].text)
        }
        for tab in SlidesFormatTab.allCases {
            XCTAssertEqual(SlideRibbon.moreToolsGroup(tab), c["moreToolsGroup"]["phone"][tab.rawValue].text)
        }
    }

    /// Spec §7: each tab's fit at 1280/960/884/600 (the window less the row's 32 of padding).
    func testFitsAtTheFourWidths() throws {
        for entry in try cases()["tabs"].array {
            let tab = try XCTUnwrap(SlideRibbon.Tab(rawValue: entry["tab"].text))
            for width in [1280, 960, 884, 600] {
                let e = entry["fits"][String(width)].array
                let expected = OfficeRibbonFit.Fit(groups: Int(e[0].number), items: Int(e[1].number), more: e[2].flag)
                XCTAssertEqual(OfficeRibbonFit.fit(SlideRibbon.widths(tab), available: Double(width) - SlideRibbon.rowPadding), expected, "\(tab) at \(width)")
            }
        }
        // The narrowest wide window still shows something before More, on every tab.
        for tab in SlideRibbon.Tab.allCases {
            let fit = OfficeRibbonFit.fit(SlideRibbon.widths(tab), available: 600 - SlideRibbon.rowPadding)
            XCTAssertTrue(fit.groups > 0 || fit.items > 0, "\(tab) at 600")
        }
    }

    /// Spec §7: every ribbon tool's command id exists in controls.json; non-catalog ids are the allow-list; a tool
    /// with neither is one of the UI-only tools.
    func testEveryRibbonCommandExists() throws {
        let catalog = try catalog()
        let ids = Set(catalog["controls"].array.map { $0["id"].text })
        let ui = Set(try cases()["ui"].array.map(\.text))
        for tool in SlideRibbon.Tool.allCases {
            for id in tool.commands { XCTAssertTrue(ids.contains(id), "\(tool): \(id) is in controls.json") }
            for id in tool.native { XCTAssertTrue(SlideRibbon.nativeIDs.contains(id), "\(tool): \(id) is allowed") }
            if tool.commands.isEmpty && tool.native.isEmpty { XCTAssertTrue(ui.contains(tool.rawValue), "\(tool) is UI-only") }
            switch tool.action {
            case .form, .entries:
                XCTAssertFalse(SlideMoreTools.entries(for: tool.commands[0], in: catalog).isEmpty, "\(tool) opens a catalog form")
            default: break
            }
        }
        for item in SlideRibbon.arrangeItems { XCTAssertTrue(ids.contains(item.command), item.command) }
        for group in SlideRibbon.Tab.allCases.map({ SlideRibbon.moreToolsGroup($0) }) + SlidesFormatTab.allCases.map({ SlideRibbon.moreToolsGroup($0) }) {
            XCTAssertTrue(catalog["controls"].array.contains { $0["group"].text == group }, "More Tools opens on \(group)")
        }
    }

    /// Spec §4.4 / §7: every catalog command is reachable, from the ribbon or More Tools; More Tools lists every
    /// catalog entry exactly once, in catalog order, grouped by first appearance.
    func testEveryCatalogCommandIsReachable() throws {
        let catalog = try catalog()
        let controls = catalog["controls"].array
        let sections = SlideMoreTools.sections(catalog, search: "")
        XCTAssertEqual(sections.flatMap { $0.entries.map(\.index) }.sorted(), Array(controls.indices))
        var seen: [String] = []
        for control in controls where !seen.contains(control["group"].text) { seen.append(control["group"].text) }
        XCTAssertEqual(sections.map(\.group), seen)
        let ribbon = Set(SlideRibbon.Tool.allCases.flatMap(\.commands))
        let more = Set(sections.flatMap { $0.entries.map(\.command) })
        XCTAssertEqual(ribbon.union(more), Set(controls.map { $0["id"].text }))
        XCTAssertTrue(ribbon.isSubset(of: more))
    }

    /// Final review I1: a phone (no ribbon) reaches every native id through the Aa rows, the + grid or the ⋯ menu.
    func testEveryNativeIdIsReachableOnAPhone() {
        let phone = SlidesFormatTab.allCases.flatMap { SlideRibbon.phoneRows($0).joined() } + SlideRibbon.insertGrid + SlideRibbon.phoneMenu
        XCTAssertEqual(Set(phone.flatMap(\.native)), SlideRibbon.nativeIDs)
        // Find and Replace and Compare open their own sheets; the rest open the review sheet.
        XCTAssertEqual(SlideRibbon.phoneMenu.map(\.action), [.find, .review, .review, .review, .compare])
    }

    func testMoreToolsSearchEntriesAndForms() throws {
        let catalog = try catalog()
        let fill = SlideMoreTools.sections(catalog, search: "  FILL ").flatMap(\.entries)
        XCTAssertTrue(fill.contains { $0.label == "Solid fill" }, "case-insensitive, trimmed")
        XCTAssertTrue(SlideMoreTools.sections(catalog, search: "transitions").flatMap(\.entries).contains { $0.command == "transition.set" }, "the group name matches too")
        XCTAssertTrue(SlideMoreTools.sections(catalog, search: "zzzz").isEmpty)
        let fills = SlideMoreTools.entries(for: "shape.fill", in: catalog)
        XCTAssertEqual(fills.count, 6)
        let noFill = try XCTUnwrap(fills.first { $0.label == "No fill" })
        XCTAssertFalse(SlideMoreTools.needsForm(SlideMoreTools.control(noFill, in: catalog)), "no fields: runs with its params")
        XCTAssertEqual(SlideMoreTools.control(noFill, in: catalog)["params"], .object(["none": .bool(true)]))
        let solid = try XCTUnwrap(fills.first { $0.label == "Solid fill" })
        XCTAssertTrue(SlideMoreTools.needsForm(SlideMoreTools.control(solid, in: catalog)))
        XCTAssertEqual(solid.id, "slides.moretools.\(solid.index)")
    }

    /// A width change carries the open tab (spec §4.1, Review Focus 2): Aa's tab becomes the ribbon's going wide,
    /// and the ribbon's becomes Aa's going narrow where Aa has a matching tab.
    func testTheTabIsCarriedAcrossAWidthChange() {
        let wide: [SlidesFormatTab: SlideRibbon.Tab] = [.text: .home, .shape: .shape, .arrange: .home, .table: .table, .picture: .picture,
                                                        .chart: .chart, .slide: .home, .design: .design, .animate: .animate]
        for tab in SlidesFormatTab.allCases { XCTAssertEqual(SlideRibbon.Tab(carrying: tab), wide[tab], "\(tab)") }
        let narrow: [SlideRibbon.Tab: SlidesFormatTab] = [.home: .text, .design: .design, .animate: .animate, .shape: .shape,
                                                          .picture: .picture, .table: .table, .chart: .chart]
        for tab in SlideRibbon.Tab.allCases { XCTAssertEqual(SlidesFormatTab(carrying: tab), narrow[tab], "\(tab)") }
    }

    /// Docs' Table-tab rule (spec §4.2) and Review Focus 1; the rows are shared with Android (ribbon-cases.json).
    func testContextTabsAndTheTabAfterASelectionChange() throws {
        XCTAssertEqual(SlideRibbon.tabs(context: nil), [.home, .insert, .design, .animate, .slideShow, .review, .view])
        XCTAssertEqual(SlideRibbon.tabs(context: .table).last, .table)
        XCTAssertEqual(SlideRibbon.tabs(context: .picture).count, 8)
        func context(_ value: DeckValue) throws -> SlideSelectionFormat.Context? {
            value.text.isEmpty ? nil : try XCTUnwrap(SlideSelectionFormat.Context(rawValue: value.text))
        }
        let rows = try cases()["nextTab"].array
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            let current = try XCTUnwrap(SlideRibbon.Tab(rawValue: row["current"].text))
            let old = try context(row["old"]), new = try context(row["new"])
            XCTAssertEqual(SlideRibbon.nextTab(current: current, old: old, new: new).rawValue, row["expected"].text,
                           "\(current) \(String(describing: old))→\(String(describing: new))")
        }
    }

    func testTogglesSendTheStateTheySet() throws {
        let rows = try cases()["toggles"].array
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            var f = SlideSelectionFormat()
            f.kind = try XCTUnwrap(SlideSelectionFormat.Kind(rawValue: row["format"]["kind"].text))
            f.bold = row["format"]["bold"].flag
            f.bullets = row["format"]["bullets"].flag
            f.italic = row["format"]["italic"].flag
            f.underline = row["format"]["underline"].flag
            f.strike = row["format"]["strike"].flag
            f.numbering = row["format"]["numbering"].flag
            f.align = SlideSelectionFormat.Align(rawValue: row["format"]["align"].text)
            let tool = try XCTUnwrap(SlideRibbon.Tool(rawValue: row["tool"].text))
            let isOn: Bool? = if case .bool(let b) = row["isOn"] { b } else { nil }
            XCTAssertEqual(SlideRibbon.isOn(tool, f), isOn, "\(tool) isOn")
            guard case .object(let params) = row["params"] else { return XCTFail("\(tool) params") }
            XCTAssertEqual(SlideRibbon.params(tool, f), params, "\(tool) params")
        }
    }

    func testEnabledFollowsTheCommandsAndBusy() throws {
        let rows = try cases()["enabled"].array
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            let tool = try XCTUnwrap(SlideRibbon.Tool(rawValue: row["tool"].text))
            let on = Set(row["enabledCommands"].array.map(\.text))
            XCTAssertEqual(SlideRibbon.enabled(tool, busy: row["busy"].flag) { on.contains($0) }, row["expected"].flag, "\(tool)")
        }
    }

    /// A video or audio selection opens More Tools on Media, a picture on Pictures.
    func testMediaSelectionOpensMoreToolsOnMedia() throws {
        let media = try cases()["moreToolsGroupForMedia"]
        XCTAssertEqual(SlideRibbon.moreToolsGroup(SlideRibbon.Tab.picture, kind: .media), media["ribbon"]["picture"].text)
        XCTAssertEqual(SlideRibbon.moreToolsGroup(SlideRibbon.Tab.picture, kind: .picture), "Pictures")
        XCTAssertEqual(SlideRibbon.moreToolsGroup(SlideRibbon.Tab.picture), "Pictures")
        XCTAssertEqual(SlideRibbon.moreToolsGroup(SlidesFormatTab.picture, kind: .media), media["phone"]["picture"].text)
        XCTAssertEqual(SlideRibbon.moreToolsGroup(SlidesFormatTab.picture, kind: .picture), "Pictures")
        XCTAssertEqual(SlideRibbon.moreToolsGroup(SlideRibbon.Tab.shape, kind: .media), "Fill and line", "only the Picture tab changes")
        let catalog = try catalog()
        XCTAssertTrue(catalog["controls"].array.contains { $0["group"].text == media["ribbon"]["picture"].text })
    }

    /// Ruling 3: More Tools is the last group of every tab, and the ribbon draws only catalog (or allowed) commands.
    func testMoreToolsEndsEveryTabAndRibbonCommandsAreCatalogCommands() throws {
        for entry in SlideRibbon.tabs {
            let last = try XCTUnwrap(entry.groups.last, "\(entry.tab)")
            XCTAssertEqual(last.group, .tools, "\(entry.tab)")
            XCTAssertEqual(last.tools, [.moreTools], "\(entry.tab)")
        }
        let ids = Set(try catalog()["controls"].array.map { $0["id"].text })
        XCTAssertTrue(Set(SlideRibbon.Tool.allCases.flatMap(\.commands)).isSubset(of: ids))
    }

    func testMoreToolsSearchTrimsNewlines() throws {
        let catalog = try catalog()
        let plain = SlideMoreTools.sections(catalog, search: "fill").flatMap(\.entries).map(\.index)
        XCTAssertFalse(plain.isEmpty)
        XCTAssertEqual(SlideMoreTools.sections(catalog, search: "\n fill\t\n").flatMap(\.entries).map(\.index), plain)
    }

    /// S4 Task 8 (the German Design row's audit finding): a caption keeps 6 points inside each edge of its 72-point tile
    /// when its segments wrap into two lines there at a scale down to 85%, so two captions are at least 16 apart;
    /// otherwise it has the whole tile at full scale, as before. The declared width never changes.
    func testACaptionKeepsClearOfItsNeighbours() {
        XCTAssertEqual(SlideRibbon.labelled - 2 * SlideRibbon.captionInset, 60)
        // The default row: 29 points of room, a 13.4-point line, so two lines.
        func box(_ widths: [Double], lineHeight: Double = 13.4, height: Double = 29) -> SlideRibbon.Caption {
            SlideRibbon.captionBox(widths.map { ($0, 3) }, lineHeight: lineHeight, height: height)
        }
        XCTAssertEqual(SlideRibbon.captionRoom(largeText: false), 29)
        XCTAssertEqual(SlideRibbon.captionRoom(largeText: true), 37)
        XCTAssertEqual(box([42]), SlideRibbon.Caption(width: 60, scale: 1, lines: 2))
        // "Hintergrund" (63): one word, drawn at 59/63 to fit the inset on one line.
        let background = box([63])
        XCTAssertEqual(background.width, 60)
        XCTAssertEqual(background.scale, 59.0 / 63, accuracy: 0.0001)
        // "Von Beginn an" (75 on one line) wraps at its words at full size rather than shrinking beside "Ab aktueller".
        XCTAssertEqual(box([21, 37, 13]), SlideRibbon.Caption(width: 60, scale: 1, lines: 2))
        // Where the room holds one line only, even at 85% (24-point lines in 37), it stays on one line: the whole tile,
        // shrinking as before, never a second line spilling out of the row.
        XCTAssertEqual(box([21, 37, 13], lineHeight: 24, height: 37), SlideRibbon.Caption(width: 72, scale: 1, lines: 1))
        XCTAssertEqual(box([42], lineHeight: 24, height: 37), SlideRibbon.Caption(width: 60, scale: 1, lines: 1))
        // A smaller scale that makes room for the second line takes it (20-point lines: two fit at 93%).
        let shrunkToTwo = box([21, 37, 13], lineHeight: 20, height: 37)
        XCTAssertEqual(shrunkToTwo.width, 60)
        XCTAssertEqual(shrunkToTwo.lines, 2)
        XCTAssertLessThanOrEqual(2 * 20 * shrunkToTwo.scale, 37.5)
        // Two long words each shrink to fit their own line.
        let twoLong = box([66, 66])
        XCTAssertEqual(twoLong.width, 60)
        XCTAssertGreaterThanOrEqual(twoLong.scale, SlideRibbon.captionScale)
        XCTAssertEqual(SlideRibbon.captionLines([(66, 3), (66, 3)], scale: twoLong.scale, width: 59), 2)
        // A word that would shrink past 85% ("Воспроизведение", 98), or words needing three lines, keep the whole tile.
        XCTAssertEqual(box([98]), SlideRibbon.Caption(width: 72, scale: 1, lines: 2))
        XCTAssertEqual(box([50, 50, 50]), SlideRibbon.Caption(width: 72, scale: 1, lines: 2))
    }

    /// The same, measured in the real caption font with UAX #14 segments (fix round 1): German, Japanese (no spaces: it
    /// breaks between characters) and Russian captions take the inset. A word wider than the inset at 85% ("Произвольные",
    /// 81 points, or "Воспроизведение") can't without breaking it, so it keeps the whole tile, as every language did.
    @MainActor
    func testRealCaptionsInGermanJapaneseAndRussianTakeTheInset() {
        let font = SlidesCaptionLayout.font(typeSize: .large, bold: false)
        func box(_ text: String) -> SlideRibbon.Caption {
            SlideRibbon.captionBox(SlidesCaptionLayout.segments(text, font: font), lineHeight: Double(font.lineHeight),
                                   height: SlideRibbon.captionRoom(largeText: false))
        }
        for text in ["Hintergrund", "Foliengröße", "Von Beginn an", "Kopf- und Fußzeile", "ヘッダーとフッター", "目的別スライドショー",
                     "Дата и время", "Номер слайда", "Новый слайд"] {
            let caption = box(text)
            XCTAssertEqual(caption.width, 60, "\(text): \(SlidesCaptionLayout.segments(text, font: font)) line \(font.lineHeight)")
            XCTAssertGreaterThanOrEqual(caption.scale, SlideRibbon.captionScale, text)
        }
        XCTAssertGreaterThan(SlidesCaptionLayout.segments("ヘッダーとフッター", font: font).count, 1, "Japanese breaks between characters")
        XCTAssertEqual(SlidesCaptionLayout.segments("Von Beginn an", font: font).count, 3)
        XCTAssertEqual(SlidesCaptionLayout.segments("Kopf- und Fußzeile", font: font).count, 3, "German breaks after Kopf-")
        // Manrope `micro` is narrower than SF caption2: the word fits on one line.
        XCTAssertEqual(box("Воспроизведение"), SlideRibbon.Caption(width: 72, scale: 1, lines: 1))
        XCTAssertEqual(box("Произвольные показы").width, 72)
        // Cached: the same caption at the same size is laid out once.
        XCTAssertEqual(SlidesCaptionLayout.caption("Hintergrund", typeSize: .large, bold: false).box, box("Hintergrund"))
    }
}

private extension DeckValue {
    var objectKeys: [String] { if case .object(let o) = self { return Array(o.keys) }; return [] }
}
