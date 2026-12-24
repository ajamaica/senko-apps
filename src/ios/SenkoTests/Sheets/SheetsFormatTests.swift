import UIKit
import XCTest
@testable import Senko

/// R3 Part 2 (R3d): the formatting rules without the engine: the active cell's format from `cell.get`,
/// every format command's params, points × 4/3, the currency and accounting codes per locale, the
/// number categories, the merge check, the ribbon's tabs bound to the command table and its fit, the
/// Sheets shortcut table pinned by src/shared/sheets/shortcuts.json, the key commands, typing with
/// Option, and Format… on phones. Android mirror: SheetFormatTest.kt, SheetShortcutsTest.kt.
final class SheetsFormatTests: XCTestCase {
    private static let shared = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("shared/sheets")

    // MARK: Format state

    func testTheCellsFormatIsReadFromGridCraftsStyle() {
        let result: [String: Any] = [
            "cell": "B2", "input": "4", "formula": NSNull(), "merge": NSNull(), "value": 4.0,
            "style": [
                "align": ["h": "Center", "v": "Top", "wrap": true, "indent": 0],
                "font": ["bold": true, "italic": false, "name": "Arial", "size": 14.0, "strike": true, "underline": "Single", "color": "Auto"],
                "num_fmt": "0.00%",
            ],
        ]
        let format = SheetCellFormat.of(result)
        XCTAssertEqual(format, SheetCellFormat(bold: true, italic: false, underline: true, strike: true, font: "Arial", size: 14,
                                               horizontal: .center, vertical: .top, wrap: true, numberCode: "0.00%", merged: false))
        XCTAssertEqual(SheetCellValue(result["value"]), .number(4))
        XCTAssertEqual(SheetCellValue("Tea"), .text("Tea"))
        XCTAssertEqual(SheetCellValue(NSNumber(value: true)), .text("TRUE"))
        XCTAssertNil(SheetCellValue(NSNull()))
        XCTAssertNil(SheetCellValue(nil))
        // Defaults, a merge, and the other alignments.
        XCTAssertEqual(SheetCellFormat.of(nil), .plain)
        XCTAssertTrue(SheetCellFormat.of(["merge": "A1:B2"]).merged)
        let other = SheetCellFormat.of(["style": ["align": ["h": "Justify", "v": "Center"], "font": ["underline": "None"], "num_fmt": ""]])
        XCTAssertEqual(other.horizontal, .other)
        XCTAssertEqual(other.vertical, .middle)
        XCTAssertFalse(other.underline)
        XCTAssertEqual(other.numberCode, "General")
        // Colours come from the viewport.
        let colored = format.withColors(font: SheetColor(rgb: 0xC00000), fill: SheetColor(rgb: 0xFFFF00))
        XCTAssertEqual(colored.color, "C00000")
        XCTAssertEqual(colored.fill, "FFFF00")
    }

    // MARK: Commands

    private func params(_ command: SheetFormatCommand) -> NSDictionary { command.params.mapValues(\.base) as NSDictionary }

    func testEachFormatCommandsParams() {
        let bold = SheetCellFormat(bold: true)
        XCTAssertEqual(SheetFormats.toggle(.bold, range: "A1:B2", format: bold), SheetFormatCommand(id: "home.bold", params: ["range": "A1:B2", "on": false]))
        XCTAssertEqual(SheetFormats.toggle(.italic, range: "A1", format: bold).params["on"], true)
        XCTAssertEqual(SheetFormats.toggle(.strike, range: "A1", format: bold).id, "home.strikethrough")
        XCTAssertEqual(SheetFormats.toggle(.wrap, range: "B:B", format: .plain), SheetFormatCommand(id: "home.wrapText", params: ["range": "B:B", "on": true]))
        XCTAssertEqual(SheetFormats.Align.allCases.map(\.command),
                       ["home.alignLeft", "home.alignCenter", "home.alignRight", "home.alignTop", "home.alignMiddle", "home.alignBottom"])
        XCTAssertEqual(SheetFormats.fontName(range: "A1", name: "Arial").params["name"], "Arial")
        XCTAssertEqual(SheetFormats.fontSize(range: "A1", points: 14).params["size"], 14.0)
        XCTAssertEqual(params(SheetFormats.fontColor(range: "A1", rgb: "C00000")), ["range": "A1", "color": "#C00000"])
        XCTAssertEqual(params(SheetFormats.fontColor(range: "A1", rgb: nil)), ["range": "A1", "color": "auto"])
        XCTAssertEqual(params(SheetFormats.fillColor(range: "A1", rgb: nil)), ["range": "A1", "color": "none"])
        XCTAssertEqual(SheetFormats.Border.allCases.map(\.preset), ["all", "outside", "none", "bottom", "top", "left", "right"])
        XCTAssertEqual(params(SheetFormats.borders(range: "A1:C3", border: .outside)), ["range": "A1:C3", "preset": "outside"])
        XCTAssertEqual(SheetFormats.merge(range: "A1:B2").id, "home.mergeCells")
        XCTAssertEqual(SheetFormats.unmerge(range: "A1:B2").id, "home.unmergeCells")
    }

    func testSizesArePointsTimesFourThirds() {
        XCTAssertEqual(SheetFormats.modelUnits(30), 40)
        XCTAssertEqual(SheetFormats.modelUnits(75), 100)
        XCTAssertEqual(SheetFormats.modelUnits(15), 20)
        XCTAssertEqual(SheetFormats.modelUnits(10), 13.33)
        XCTAssertEqual(params(SheetFormats.rowHeight(rows: "2:3", points: 18)), ["rows": "2:3", "height": 24])
        XCTAssertEqual(params(SheetFormats.columnWidth(cols: "B:D", points: 75)), ["cols": "B:D", "width": 100])
        XCTAssertEqual(SheetFormats.autofitRows("1:4"), SheetFormatCommand(id: "home.autofitRowHeight", params: ["rows": "1:4"]))
        XCTAssertEqual(SheetFormats.autofitColumns("A:C"), SheetFormatCommand(id: "home.autofitColumnWidth", params: ["cols": "A:C"]))
        XCTAssertEqual(SheetFormats.parsePoints("18", range: SheetFormats.rowPoints), 18)
        XCTAssertEqual(SheetFormats.parsePoints(" 18,5 ", range: SheetFormats.rowPoints), 18.5)
        XCTAssertNil(SheetFormats.parsePoints("410", range: SheetFormats.rowPoints))
        XCTAssertEqual(SheetFormats.parsePoints("1790", range: SheetFormats.columnPoints), 1790)
        XCTAssertNil(SheetFormats.parsePoints("-1", range: SheetFormats.columnPoints))
        XCTAssertNil(SheetFormats.parsePoints("wide", range: SheetFormats.columnPoints))
        XCTAssertEqual(SheetFormats.pointsText(15), "15")
        XCTAssertEqual(SheetFormats.pointsText(39.75).replacingOccurrences(of: ",", with: "."), "39.75")
    }

    // MARK: Number formats

    func testCurrencyAndAccountingCodesPerLocale() {
        func money(_ id: String) -> SheetNumberFormats.Money { SheetNumberFormats.money(Locale(identifier: id)) }
        let us = money("en_US")
        XCTAssertEqual(us, SheetNumberFormats.usDollar)
        XCTAssertEqual(SheetNumberFormats.currencyCode(us), "\"$\"#,##0.00")
        XCTAssertEqual(SheetNumberFormats.accountingCode(us), "_(\"$\"* #,##0.00_);_(\"$\"* (#,##0.00);_(\"$\"* \"-\"??_);_(@_)")
        let de = money("de_DE")
        XCTAssertEqual(de, SheetNumberFormats.Money(symbol: "€", prefix: false, space: true, decimals: 2))
        XCTAssertEqual(SheetNumberFormats.currencyCode(de), "#,##0.00 \"€\"")
        XCTAssertEqual(SheetNumberFormats.accountingCode(de), "_-* #,##0.00 \"€\"_-;-* #,##0.00 \"€\"_-;_-* \"-\"?? \"€\"_-;_-@_-")
        let fr = money("fr_FR")
        XCTAssertEqual(SheetNumberFormats.currencyCode(fr), "#,##0.00 \"€\"")
        let jp = money("ja_JP")
        XCTAssertEqual(jp.decimals, 0)
        XCTAssertTrue(jp.prefix)
        XCTAssertEqual(SheetNumberFormats.currencyCode(jp), "\"\(jp.symbol)\"#,##0")
        XCTAssertTrue(["￥", "¥"].contains(jp.symbol), jp.symbol)
        XCTAssertEqual(SheetNumberFormats.currencyCode(money("en_GB")), "\"£\"#,##0.00")
        // A suffix without a space, and a prefix with one.
        XCTAssertEqual(SheetNumberFormats.currencyCode(.init(symbol: "kr", prefix: false, space: false, decimals: 2)), "#,##0.00\"kr\"")
        XCTAssertEqual(SheetNumberFormats.currencyCode(.init(symbol: "CHF", prefix: true, space: true, decimals: 2)), "\"CHF\" #,##0.00")
        // A language without a country still gives a code.
        XCTAssertFalse(SheetNumberFormats.currencyCode(money("de")).isEmpty)
    }

    func testEachCategorysParamsAndExample() {
        let us = SheetNumberFormats.usDollar
        func p(_ c: SheetNumberFormats.Category, _ custom: String? = nil) -> NSDictionary {
            SheetNumberFormats.params(c, range: "A1", money: us, custom: custom).mapValues(\.base) as NSDictionary
        }
        XCTAssertEqual(p(.general), ["range": "A1", "format": "General"])
        XCTAssertEqual(p(.number), ["range": "A1", "format": "Number"])
        XCTAssertEqual(p(.currency), ["range": "A1", "code": "\"$\"#,##0.00"])
        XCTAssertEqual(p(.accounting)["code"] as? String, SheetNumberFormats.accountingCode(us), "Accounting always sends its code")
        XCTAssertEqual(p(.percent), ["range": "A1", "format": "Percentage"])
        XCTAssertEqual(p(.date), ["range": "A1", "format": "Short Date"])
        XCTAssertEqual(p(.time), ["range": "A1", "format": "Time"])
        XCTAssertEqual(p(.text), ["range": "A1", "format": "Text"])
        XCTAssertEqual(p(.custom, "0.000"), ["range": "A1", "code": "0.000"])
        // Each example uses the code its category sets, and the category reads back from it.
        for category in SheetNumberFormats.Category.allCases where category != .custom {
            let code = SheetNumberFormats.exampleCode(category, money: us, current: "0.0E+00")
            XCTAssertEqual(SheetNumberFormats.category(code, money: us), category, code)
        }
        XCTAssertEqual(SheetNumberFormats.exampleCode(.custom, money: us, current: "0.0E+00"), "0.0E+00")
        let request = try? JSONSerialization.jsonObject(with: SheetNumberFormats.formatRequest(.text("Tea"), code: "@", locale: Data("{\"decimalSeparator\":\",\"}".utf8))) as? NSDictionary
        XCTAssertEqual(request, ["value": ["text": "Tea"], "code": "@", "locale": ["decimalSeparator": ","]])
    }

    /// Multi-section codes are filed by their first section (settled on Android, review M4).
    func testACodeShowsAsItsCategory() {
        let us = SheetNumberFormats.usDollar
        let cases: [(String, SheetNumberFormats.Category)] = [
            ("General", .general), ("", .general), ("@", .text),
            ("0", .number), ("0.00", .number), ("#,##0", .number), ("#,##0.00;[Red]-#,##0.00", .number),
            ("#,##0.00_);(#,##0.00)", .number), ("#,##0.00_);[Red](#,##0.00)", .number), ("0;-0;0", .number),
            ("#,##0.000;[Red]-#,##0.000", .number),
            ("\"$\"#,##0.00", .currency), ("\"$\"#,##0.00_);[Red](\"$\"#,##0.00)", .currency), ("\"€\"#,##0.00;[Red]-\"€\"#,##0.00", .currency),
            ("#,##0.00 \"€\";-#,##0.00 \"€\"", .currency), ("[$€-407] #,##0.00;-[$€-407] #,##0.00", .currency),
            ("_(\"$\"* #,##0.00_);_(\"$\"* (#,##0.00);_(\"$\"* \"-\"??_);_(@_)", .accounting),
            ("_(* #,##0.00_);_(* (#,##0.00);_(* \"-\"??_);_(@_)", .accounting),
            ("0%", .percent), ("0.00%", .percent), ("0.00%;[Red]-0.00%", .percent),
            ("m/d/yyyy", .date), ("d-mmm-yy;@", .date), ("[$-F800]dddd, mmmm dd, yyyy", .date),
            ("[$-F400]h:mm:ss AM/PM", .time), ("h:mm", .time), ("mm:ss", .time),
            ("0.0E+00", .custom), ("# ?/?", .custom),
        ]
        for (code, category) in cases {
            XCTAssertEqual(SheetNumberFormats.category(code, money: us), category, code)
        }
        XCTAssertEqual(SheetNumberFormats.firstSection("\"a;b\"0;-0"), "\"a;b\"0")
        XCTAssertEqual(SheetNumberFormats.firstSection("0\\;0;x"), "0\\;0")
    }

    // MARK: Merge

    func testMergeReadsAtMostTenThousandCellsAndFindsLostValues() {
        XCTAssertEqual(SheetMerge.reads(SheetRange(row: 0, col: 0, rows: 3, cols: 3), used: nil), [])
        XCTAssertEqual(SheetMerge.reads(SheetRange(row: 0, col: 0, rows: 3, cols: 3), used: SheetRange(row: 5, col: 5, rows: 2, cols: 2)), [])
        XCTAssertEqual(SheetMerge.reads(SheetRange(row: 0, col: 0, rows: 10, cols: 10), used: SheetRange(row: 2, col: 1, rows: 3, cols: 2)),
                       [SheetRange(row: 2, col: 1, rows: 3, cols: 2)])
        let big = SheetMerge.reads(SheetRange(row: 0, col: 0, rows: SheetLimits.rows, cols: 3), used: SheetRange(row: 0, col: 0, rows: 25_000, cols: 3))
        XCTAssertTrue(big.allSatisfy { $0.rows * $0.cols <= SheetMerge.maxCells })
        XCTAssertEqual(big.map { $0.rows * $0.cols }.reduce(0, +), 75_000)
        let wide = SheetMerge.reads(SheetRange(row: 0, col: 0, rows: 3, cols: SheetLimits.cols), used: SheetRange(row: 0, col: 0, rows: 3, cols: 16_384))
        XCTAssertTrue(wide.allSatisfy { $0.rows * $0.cols <= SheetMerge.maxCells })
        XCTAssertEqual(wide.map { $0.rows * $0.cols }.reduce(0, +), 3 * 16_384)

        func cell(_ r: Int, _ c: Int, _ kind: String) -> SheetViewport.Cell {
            try! JSONDecoder().decode(SheetViewport.Cell.self, from: Data("{\"r\":\(r),\"c\":\(c),\"text\":\"x\",\"kind\":\"\(kind)\"}".utf8))
        }
        let range = SheetRange(row: 0, col: 0, rows: 2, cols: 2)
        XCTAssertFalse(SheetMerge.losesValues(range, cells: [cell(0, 0, "number")]), "only the upper-left value")
        XCTAssertFalse(SheetMerge.losesValues(range, cells: [cell(0, 0, "text"), cell(1, 1, "empty"), cell(3, 3, "text")]))
        XCTAssertTrue(SheetMerge.losesValues(range, cells: [cell(0, 0, "text"), cell(1, 0, "text")]))
    }

    // MARK: The ribbon

    func testTheRibbonIsBoundToTheCommandTable() throws {
        let table = try String(contentsOf: Self.shared.appendingPathComponent("editing-commands.md"), encoding: .utf8)
        XCTAssertEqual(SheetRibbon.tabs.map(\.tab), [.home, .cells, .data, .analyze])
        XCTAssertEqual(SheetRibbon.tabs.map { $0.groups.map(\.group) },
                       [[.clipboard, .font, .alignment, .number], [.rows, .columns, .sheets, .size], [.sortFilter, .fill, .clear, .insert],
                        [.analysis, .audit, .structure, .solve]])
        let tools = SheetRibbon.tabs.flatMap { $0.groups.flatMap(\.tools) }
        XCTAssertEqual(tools.count, Set(tools).count, "every tool once")
        XCTAssertEqual(Set(tools), Set(SheetRibbon.Tool.allCases))
        for tool in tools {
            XCTAssertFalse(tool.commands.isEmpty)
            for id in tool.commands { XCTAssertTrue(table.contains("`\(id)`"), "\(id) is in editing-commands.md") }
        }
        // History isn't in the ribbon; Paste is one menu with Paste Values; Number is a compact menu.
        XCTAssertFalse(tools.flatMap(\.commands).contains("edit.undo"))
        XCTAssertEqual(SheetRibbon.Tool.paste.commands, ["edit.paste", "edit.pasteSpecial"])
        XCTAssertEqual(SheetRibbon.Tool.paste.width, SheetRibbon.menu)
        XCTAssertEqual(SheetRibbon.Tool.numberFormat.width, SheetRibbon.menu)
        // The commands each tab runs, as the spec lists them.
        func ids(_ tab: SheetRibbon.Tab) -> Set<String> { Set(SheetRibbon.groups(tab).joined().flatMap(\.commands)) }
        XCTAssertEqual(ids(.cells), ["home.insertRows", "home.deleteRows", "home.insertColumns", "home.deleteColumns", "home.insertSheet",
                                     "home.deleteSheet", "home.rowHeight", "home.columnWidth", "home.autofitRowHeight", "home.autofitColumnWidth"])
        XCTAssertEqual(ids(.data), ["data.sortAscending", "data.sortDescending", "data.filter", "edit.fillDown", "edit.fillRight",
                                    "edit.fillSeries", "edit.clearContents", "edit.clearFormats", "edit.clearAll",
                                    "insert.chart", "insert.pivotTable"])
        // Enabled states follow SS_COMMANDS: a control is on when any of its commands is.
        let state = SheetsCommandState(enabled: ["edit.paste": false, "edit.pasteSpecial": true, "home.bold": false])
        XCTAssertTrue(SheetRibbon.enabled(.paste, state))
        XCTAssertFalse(SheetRibbon.enabled(.bold, state))
        XCTAssertFalse(SheetRibbon.enabled(.font, state), "a missing command is off")
    }

    /// The Android numbers: Home 831, Cells 795, Data 771 points (R5 added Fill › Series…, wave 2 Insert ▾); every tab
    /// fits at 960 (and at the open Fold's 884); Home collapses at 700; each tab still shows something at 600.
    func testEachTabFitsInOneRowAt960() {
        func row(_ tab: SheetRibbon.Tab) -> Double {
            let widths = SheetRibbon.widths(tab)
            return widths.map { $0.reduce(0, +) + OfficeRibbonFit.itemSpacing * Double($0.count - 1) }.reduce(0, +)
                + OfficeRibbonFit.groupGap * Double(widths.count - 1)
        }
        XCTAssertEqual(row(.home), 831)
        XCTAssertEqual(row(.cells), 795)
        XCTAssertEqual(row(.data), 771)
        XCTAssertEqual(row(.analyze), 795)
        for tab in SheetRibbon.Tab.allCases {
            for width in [1376.0, 1032, 960, 884] {
                let fit = OfficeRibbonFit.fit(SheetRibbon.widths(tab), available: width - SheetRibbon.rowPadding)
                XCTAssertEqual(fit, OfficeRibbonFit.Fit(groups: SheetRibbon.widths(tab).count, items: 0, more: false), "\(tab) at \(width)")
            }
            let narrow = OfficeRibbonFit.fit(SheetRibbon.widths(tab), available: 600 - SheetRibbon.rowPadding)
            XCTAssertTrue(narrow.groups > 0 || narrow.items > 0, "\(tab) shows something at 600")
        }
        XCTAssertTrue(OfficeRibbonFit.fit(SheetRibbon.widths(.home), available: 700 - SheetRibbon.rowPadding).more, "Home collapses at 700")
    }

    @MainActor
    func testEveryFormatSymbolExists() {
        var names = SheetRibbon.Tool.allCases.map(SheetsFormatSymbols.tool)
        names += SheetFormats.Toggle.allCases.map(SheetsFormatSymbols.toggle)
        names += SheetFormats.Align.allCases.map(SheetsFormatSymbols.align)
        names += SheetFormats.Border.allCases.map(SheetsFormatSymbols.border)
        names += [SheetsFormatSymbols.unmerge, "textformat", "paintbrush", "number", "list.clipboard"]
        for name in names { XCTAssertNotNil(UIImage(systemName: name), name) }
    }

    // MARK: Shortcuts (src/shared/sheets/shortcuts.json)

    private func shortcuts() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.shared.appendingPathComponent("shortcuts.json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func modifiers(_ value: Any?) -> Set<OfficeShortcuts.Modifier> {
        Set((value as! [String]).map { OfficeShortcuts.Modifier(rawValue: $0)! })
    }

    func testTheSheetsTableMatchesTheSharedFile() throws {
        let expected = try XCTUnwrap(try shortcuts()["shortcuts"] as? [[String: Any]]).map { s in
            OfficeShortcuts.SheetShortcut(
                command: OfficeShortcuts.SheetCommand(rawValue: s["command"] as! String)!,
                title: s["title"] as! String,
                group: OfficeShortcuts.SheetGroup(rawValue: s["group"] as! String)!,
                keys: (s["keys"] as! [[String: Any]]).map { k in
                    OfficeShortcuts.Key(key: k["key"] as! String, modifiers: modifiers(k["modifiers"]), hidden: k["hidden"] as? Bool ?? false,
                                        platforms: Set(k["platforms"] as? [String] ?? ["ios", "android"]))
                })
        }
        XCTAssertEqual(OfficeShortcuts.sheets.count, expected.count)
        for (actual, wanted) in zip(OfficeShortcuts.sheets, expected) { XCTAssertEqual(actual, wanted, wanted.command.rawValue) }
        XCTAssertEqual(OfficeShortcuts.sheets.map(\.command).sorted { $0.rawValue < $1.rawValue },
                       OfficeShortcuts.SheetCommand.allCases.sorted { $0.rawValue < $1.rawValue }, "every command once")
        for platform in ["ios", "android"] {
            var seen: [String: OfficeShortcuts.SheetCommand] = [:]
            for shortcut in OfficeShortcuts.sheets {
                for key in shortcut.keys where key.platforms.contains(platform) {
                    let id = key.key + "+" + key.modifiers.map(\.rawValue).sorted().joined(separator: "+")
                    XCTAssertNil(seen[id], "\(platform) \(id)")
                    seen[id] = shortcut.command
                }
            }
        }
        // Docs' own table is untouched by the control modifier.
        XCTAssertFalse(OfficeShortcuts.all.flatMap(\.keys).contains { $0.modifiers.contains(.control) })
    }

    func testTheSharedMatchCases() throws {
        let cases = try XCTUnwrap(try shortcuts()["match"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 20)
        for c in cases {
            let platforms = (c["platform"] as? String).map { [$0] } ?? ["ios", "android"]
            let expected = (c["expected"] as? String).map { OfficeShortcuts.SheetCommand(rawValue: $0)! }
            for platform in platforms {
                XCTAssertEqual(OfficeShortcuts.matchSheet(key: c["key"] as! String, modifiers: modifiers(c["modifiers"]), platform: platform),
                               expected, "\(c["name"] as! String) on \(platform)")
            }
        }
    }

    @MainActor
    func testTheKeyCommandsListTheIOSKeys() throws {
        try requireEnglishStrings()
        let commands = SheetGridView.sheetKeyCommands()
        let iosKeys = OfficeShortcuts.sheets.flatMap { $0.keys.filter { $0.platforms.contains("ios") } }
        XCTAssertEqual(commands.count, iosKeys.count)
        func find(_ input: String, _ flags: UIKeyModifierFlags) -> UIKeyCommand? {
            commands.first { $0.input == input && $0.modifierFlags == flags }
        }
        XCTAssertEqual(find("b", .command)?.propertyList as? String, "bold")
        XCTAssertEqual(find("b", .command)?.discoverabilityTitle, "Bold")
        XCTAssertEqual(find("u", .control)?.propertyList as? String, "editCell", "⌃U edits the cell")
        XCTAssertEqual(find("u", .command)?.propertyList as? String, "underline")
        XCTAssertEqual(find(UIKeyCommand.f2, [])?.propertyList as? String, "editCell")
        XCTAssertEqual(find("v", [.command, .shift])?.propertyList as? String, "pasteValues")
        XCTAssertEqual(find("v", .command)?.action, #selector(UIResponderStandardEditActions.paste(_:)), "the system's paste")
        XCTAssertEqual(find("a", .command)?.action, #selector(UIResponderStandardEditActions.selectAll(_:)))
        XCTAssertEqual(find("\u{8}", [])?.propertyList as? String, "clear")
        let clears = commands.filter { $0.propertyList as? String == "clear" }
        XCTAssertEqual(clears.map(\.title).sorted(), ["", "Clear Contents"],
                       "Delete is listed; Backspace clears unlisted: \(clears.map { ($0.input ?? "").unicodeScalars.map(\.value) })")
        XCTAssertEqual(find(UIKeyCommand.inputDelete, [])?.propertyList as? String, "clear")
        XCTAssertEqual(find("\r", .shift)?.propertyList as? String, "moveUp")
        XCTAssertEqual(find(UIKeyCommand.inputDownArrow, .shift)?.propertyList as? String, "extendDown")
        XCTAssertEqual(find(UIKeyCommand.inputEscape, [])?.propertyList as? String, "cancel")
        XCTAssertNil(find("y", .command), "⌘Y is Android's only")
        XCTAssertTrue(commands.filter { $0.input != "\u{8}" }.allSatisfy { !($0.discoverabilityTitle ?? "").isEmpty })
    }

    /// Characters typed with Option ("€", "@" on some layouts) start a cell edit and are never shortcuts.
    @MainActor
    func testOptionCharactersType() {
        XCTAssertEqual(SheetGridView.typed("€", modifiers: .alternate), "€")
        XCTAssertEqual(SheetGridView.typed("@", modifiers: [.alternate, .shift]), "@")
        XCTAssertEqual(SheetGridView.typed("Ł", modifiers: [.control, .alternate]), "Ł")
        XCTAssertEqual(SheetGridView.typed("b", modifiers: []), "b")
        XCTAssertNil(SheetGridView.typed("b", modifiers: .command))
        XCTAssertNil(SheetGridView.typed("u", modifiers: .control))
        XCTAssertNil(SheetGridView.typed("\r", modifiers: []))
        XCTAssertNil(SheetGridView.typed("\u{F700}", modifiers: []), "an arrow's private-use character")
        XCTAssertNil(OfficeShortcuts.matchSheet(key: "e", modifiers: [.alt], platform: "ios"))
        XCTAssertNil(OfficeShortcuts.matchSheet(key: "e", modifiers: [.primary, .alt], platform: "ios"))
    }

    // MARK: The menu

    @MainActor
    func testFormatIsInThePhonesMenuOnly() throws {
        try requireEnglishStrings()
        let all = SheetsCommandState(enabled: Dictionary(uniqueKeysWithValues: SheetsAction.allCases.map { ($0.commandID, true) }))
        let one = SheetSelection(cell: SheetCell(row: 0, col: 0))
        let phone = SheetsMenu.entries(selection: one, commands: all, canPaste: true, format: true).flatMap(\.leaves)
        XCTAssertEqual(phone.last?.action, .format)
        XCTAssertEqual(phone.last?.title, "Format…")
        XCTAssertEqual(phone.last?.enabled, true)
        XCTAssertFalse(SheetsMenu.entries(selection: one, commands: all, canPaste: true).flatMap(\.leaves).contains { $0.action == .format })
        XCTAssertFalse(SheetsAction.format.changesContent, "the sheet's formats ask U-3 themselves")
    }

    // MARK: The pointer

    @MainActor
    func testThePointerShapes() {
        XCTAssertNotNil(SheetGridView.pointerStyle(for: "fill"))
        XCTAssertNotNil(SheetGridView.pointerStyle(for: "column.3"))
        XCTAssertNotNil(SheetGridView.pointerStyle(for: "row.0"))
        XCTAssertNil(SheetGridView.pointerStyle(for: nil))
        XCTAssertEqual(SheetGridView.Line.column(3).pointerID, "column.3")
        XCTAssertEqual(SheetGridView.Line.row(2).index, 2)
        XCTAssertTrue(SheetGridView.Line.column(0).isColumn)
    }
}
