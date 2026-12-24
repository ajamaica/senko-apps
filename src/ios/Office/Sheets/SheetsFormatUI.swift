import SwiftUI

// R3 Part 2 (R3d): the phone format sheet, the wide ribbon (Home, Cells, Data) and their dialogs. They
// reuse Docs' format controls (OfficeFormatControls' buttons, fields and swatches, OfficeRibbonRow,
// OfficeRibbonTabStrip, OfficeRibbonFit) in the Sheets theme. Every control runs one command on the
// selection through the model (U-3, the lane, one undo step), and is disabled while its command
// isn't enabled in `SS_COMMANDS`. Android: SheetFormatUi.kt.

extension OfficeFormatPalette {
    /// The Sheets screen's theme, light and dark (the accent is lighter on dark).
    static var sheets: OfficeFormatPalette {
        OfficeFormatPalette(ink: SenkoColor.ink, field: SenkoColor.raised, tile: SenkoColor.raised, accent: SenkoColor.ember,
                            secondary: SenkoColor.secondary, emptySwatch: SenkoColor.line)
    }
}

/// The SF Symbols the Sheets format controls draw (a unit test checks each one exists).
enum SheetsFormatSymbols {
    static func toggle(_ toggle: SheetFormats.Toggle) -> String {
        switch toggle {
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .strike: "strikethrough"
        case .wrap: "arrow.turn.down.left" // direction: absolute (cell text wrap, sheet grid stays left-to-right)
        }
    }

    static func align(_ align: SheetFormats.Align) -> String {
        switch align {
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        case .top: "align.vertical.top"
        case .middle: "align.vertical.center"
        case .bottom: "align.vertical.bottom"
        }
    }

    static func border(_ border: SheetFormats.Border) -> String {
        switch border {
        case .all: "square.grid.3x3"
        case .outside: "square"
        case .none: "square.dashed"
        case .bottom: "arrow.down.to.line"
        case .top: "arrow.up.to.line"
        case .left: "arrow.left.to.line" // direction: absolute (cell border side, sheet grid stays left-to-right)
        case .right: "arrow.right.to.line" // direction: absolute (cell border side, sheet grid stays left-to-right)
        }
    }

    static func tool(_ tool: SheetRibbon.Tool) -> String {
        switch tool {
        case .cut: "scissors"
        case .copy: "doc.on.doc"
        case .paste: "doc.on.clipboard"
        case .font: "textformat"
        case .size: "textformat.size"
        case .bold: "bold"
        case .italic: "italic"
        case .underline: "underline"
        case .fontColor: "textformat"
        case .fillColor: "paintbrush"
        case .borders: "square.grid.3x3"
        case .align: "text.alignleft"
        case .merge: "arrow.right.and.line.vertical.and.arrow.left"
        case .numberFormat: "number"
        case .insertRows: "plus.rectangle"
        case .deleteRows: "minus.rectangle"
        case .insertColumns: "plus.rectangle.portrait"
        case .deleteColumns: "minus.rectangle.portrait"
        case .insertSheet: "plus.square.on.square"
        case .deleteSheet: "trash"
        case .rowHeight: "arrow.up.and.down"
        case .columnWidth: "arrow.left.and.right"
        case .autofitRows: "arrow.up.and.down.square"
        case .autofitColumns: "arrow.left.and.right.square"
        case .sortAscending: "arrow.up"
        case .sortDescending: "arrow.down"
        case .filter: "line.3.horizontal.decrease.circle"
        case .fillDown: "arrow.down.to.line"
        case .fillRight: "arrow.right.to.line" // direction: absolute (fill toward the next column, sheet grid stays left-to-right)
        case .fillSeries: "list.number"
        case .clearContents: "eraser"
        case .clearFormats: "eraser.line.dashed"
        case .clearAll: "xmark.square"
        case .insert: "chart.bar"
        case .totals: "sum"
        case .toNumbers: "textformat.123"
        case .precedents: "arrow.down.backward" // direction: absolute (an arrow into the cell, sheet grid stays left-to-right)
        case .dependents: "arrow.up.forward" // direction: absolute (an arrow out of the cell, sheet grid stays left-to-right)
        case .traceError: "exclamationmark.triangle"
        case .removeArrows: "eraser.line.dashed"
        case .outline: "rectangle.3.group"
        case .pickList: "list.bullet.rectangle"
        case .moveCells: "arrow.up.and.down.and.arrow.left.and.right"
        case .solver: "function"
        }
    }

    static let unmerge = "arrow.left.and.line.vertical.and.arrow.right"
    static let checkmark = "checkmark"
}

/// The words the format controls use, in one place (the ribbon, the sheet and the tests).
enum SheetsFormatWords {
    static func toggle(_ toggle: SheetFormats.Toggle) -> String {
        switch toggle {
        case .bold: AppLocalized("Bold")
        case .italic: AppLocalized("Italic")
        case .underline: AppLocalized("Underline")
        case .strike: AppLocalized("Strikethrough")
        case .wrap: AppLocalized("Wrap Text")
        }
    }

    static func align(_ align: SheetFormats.Align) -> String {
        switch align {
        case .left: AppLocalized("Align Left")
        case .center: AppLocalized("Center")
        case .right: AppLocalized("Align Right")
        case .top: AppLocalized("Align Top")
        case .middle: AppLocalized("Align Middle")
        case .bottom: AppLocalized("Align Bottom")
        }
    }

    static func border(_ border: SheetFormats.Border) -> String {
        switch border {
        case .all: AppLocalized("All Borders")
        case .outside: AppLocalized("Outside Borders")
        case .none: AppLocalized("No Border")
        case .bottom: AppLocalized("Bottom Border")
        case .top: AppLocalized("Top Border")
        case .left: AppLocalized("Left Border")
        case .right: AppLocalized("Right Border")
        }
    }

    /// A ribbon control's full name (VoiceOver), and its short label under the icon (Cells and Data).
    static func tool(_ tool: SheetRibbon.Tool) -> (name: String, short: String) {
        switch tool {
        case .cut: (AppLocalized("Cut"), AppLocalized("Cut"))
        case .copy: (AppLocalized("Copy"), AppLocalized("Copy"))
        case .paste: (AppLocalized("Paste"), AppLocalized("Paste"))
        case .font: (AppLocalized("Font"), AppLocalized("Font"))
        case .size: (AppLocalized("Size"), AppLocalized("Size"))
        case .bold: (AppLocalized("Bold"), AppLocalized("Bold"))
        case .italic: (AppLocalized("Italic"), AppLocalized("Italic"))
        case .underline: (AppLocalized("Underline"), AppLocalized("Underline"))
        case .fontColor: (AppLocalized("Font Color"), AppLocalized("Font Color"))
        case .fillColor: (AppLocalized("Fill Color"), AppLocalized("Fill Color"))
        case .borders: (AppLocalized("Borders"), AppLocalized("Borders"))
        case .align: (AppLocalized("Alignment"), AppLocalized("Alignment"))
        case .merge: (AppLocalized("Merge Cells"), AppLocalized("Merge Cells"))
        case .numberFormat: (AppLocalized("Number Format"), AppLocalized("Number Format"))
        case .insertRows: (AppLocalized("Insert Rows Above"), AppLocalized("Insert Rows"))
        case .deleteRows: (AppLocalized("Delete Rows"), AppLocalized("Delete Rows"))
        case .insertColumns: (AppLocalized("Insert Columns Left"), AppLocalized("Insert Columns"))
        case .deleteColumns: (AppLocalized("Delete Columns"), AppLocalized("Delete Columns"))
        case .insertSheet: (AppLocalized("Insert Sheet"), AppLocalized("Insert Sheet"))
        case .deleteSheet: (AppLocalized("Delete Sheet"), AppLocalized("Delete Sheet"))
        case .rowHeight: (AppLocalized("Row Height"), AppLocalized("Row Height"))
        case .columnWidth: (AppLocalized("Column Width"), AppLocalized("Column Width"))
        case .autofitRows: (AppLocalized("Auto-fit Row Height"), AppLocalized("Fit Rows"))
        case .autofitColumns: (AppLocalized("Auto-fit Column Width"), AppLocalized("Fit Columns"))
        case .sortAscending: (AppLocalized("Sort Ascending"), AppLocalized("Ascending (sort)"))
        case .sortDescending: (AppLocalized("Sort Descending"), AppLocalized("Descending (sort)"))
        case .filter: (AppLocalized("Filter"), AppLocalized("Filter"))
        case .fillDown: (AppLocalized("Fill Down"), AppLocalized("Fill Down"))
        case .fillRight: (AppLocalized("Fill Right"), AppLocalized("Fill Right"))
        case .fillSeries: (AppLocalized("Fill Series…"), AppLocalized("Series…"))
        case .clearContents: (AppLocalized("Clear Contents"), AppLocalized("Contents"))
        case .clearFormats: (AppLocalized("Clear Formats"), AppLocalized("Formats"))
        case .clearAll: (AppLocalized("Clear All"), AppLocalized("All"))
        case .insert: (AppLocalized("Insert"), AppLocalized("Insert"))
        case .totals: (AppLocalized("Totals…"), AppLocalized("Totals…"))
        case .toNumbers: (AppLocalized("Text to Numbers"), AppLocalized("To Numbers"))
        case .precedents: (AppLocalized("Precedents"), AppLocalized("Precedents"))
        case .dependents: (AppLocalized("Dependents"), AppLocalized("Dependents"))
        case .traceError: (AppLocalized("Trace Error"), AppLocalized("Trace Error"))
        case .removeArrows: (AppLocalized("Remove Arrows"), AppLocalized("Remove Arrows"))
        case .outline: (AppLocalized("Outline…"), AppLocalized("Outline…"))
        case .pickList: (AppLocalized("Pick from List…"), AppLocalized("Pick List…"))
        case .moveCells: (AppLocalized("Move Cells…"), AppLocalized("Move Cells…"))
        case .solver: (AppLocalized("Solver…"), AppLocalized("Solver…"))
        }
    }

    static var refused: String { AppLocalized("Senko couldn’t use that format code.") }
}

/// `RRGGBB` as a colour.
func sheetsColor(_ hex: String?) -> UIColor? {
    guard let hex, let value = UInt32(hex, radix: 16) else { return nil }
    return UIColor(sheet: SheetColor(rgb: value))
}

// MARK: The phone format sheet

/// Phones: the format sheet, after Docs' OfficeFormatSheet: the tabs (Text, Cell, Number) beside Undo,
/// Redo and Close, over the open tab, which scrolls. The grid stays usable above it, and the selection
/// is kept above the sheet (the editor reports the sheet's top to the grid).
struct SheetsFormatSheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case text, cell, number
        var id: String { rawValue }
        var title: String {
            switch self {
            case .text: AppLocalized("Text")
            case .cell: AppLocalized("Cell")
            case .number: AppLocalized("Number")
            }
        }
    }

    @Bindable var model: SheetsDocumentModel
    /// U-3's Edit a Copy (the sheet hosts the prompt while it is up).
    let editCopy: () async -> Void
    @State private var tab = Tab.text
    @State private var sizing: SheetsSizeSheet.Kind?
    /// The size typed in the size field, applied once its sheet has gone (U-3 may ask then).
    @State private var pendingSize: (kind: SheetsSizeSheet.Kind, points: Double)?
    @State private var customOpen = false
    private let palette = OfficeFormatPalette.sheets

    var body: some View {
        VStack(spacing: 12) {
            header
            ScrollView {
                Group {
                    switch tab {
                    case .text: textTab
                    case .cell: cellTab
                    case .number: numberTab
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .padding(.top, 16)
        .padding(.horizontal, 16)
        .background(SenkoColor.surface.ignoresSafeArea())
        .foregroundStyle(SenkoColor.ink)
        .tint(SenkoColor.ember)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheets.format.sheet")
        .modifier(SheetsPromptHost(model: model, editCopy: editCopy))
        .sheet(item: $sizing, onDismiss: applyPendingSize) { kind in
            SheetsSizeSheet(kind: kind, points: kind == .row ? model.rowHeightPoints : model.columnWidthPoints) { points in
                pendingSize = (kind, points)
            }
        }
    }

    private func applyPendingSize() {
        guard let pending = pendingSize else { return }
        pendingSize = nil
        if pending.kind == .row { model.setRowHeight(pending.points) } else { model.setColumnWidth(pending.points) }
    }

    /// The tabs beside the buttons when they fit, else on a row of their own (as Docs' sheet).
    private var header: some View {
        SenkoPanelHeader { tabPicker } actions: { headerButtons }
    }

    private var tabPicker: some View {
        Picker("Tab", selection: $tab) {
            ForEach(Tab.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("sheets.format.tab")
    }

    @ViewBuilder private var headerButtons: some View {
        SenkoIconButton("arrow.uturn.backward", label: "Undo", tone: .ember) { model.undo() }
            .disabled(!model.canUndo || !model.acceptsInput)
            .accessibilityIdentifier("sheets.format.undo")
        SenkoIconButton("arrow.uturn.forward", label: "Redo", tone: .ember) { model.redo() }
            .disabled(!model.canRedo || !model.acceptsInput)
            .accessibilityIdentifier("sheets.format.redo")
        SenkoCloseButton { model.formatOpen = false }
            .accessibilityIdentifier("sheets.format.close")
    }

    // MARK: Text

    private var textTab: some View {
        let format = model.format
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                SheetsFontMenu(model: model, id: "sheets.format.font", minWidth: 150, width: nil)
                SheetsSizeStepper(model: model)
            }
            HStack(spacing: 6) {
                ForEach([SheetFormats.Toggle.bold, .italic, .underline, .strike], id: \.self) { toggle in
                    OfficeFormatControls.toggleButton(SheetsFormatSymbols.toggle(toggle), SheetsFormatWords.toggle(toggle),
                                                      id: "sheets.format.\(toggle.rawValue)", on: toggle.isOn(format),
                                                      enabled: model.canFormat(toggle.command), palette: palette) { model.toggle(toggle) }
                }
            }
            SheetsSwatchRow(title: AppLocalized("Font Color"), id: "sheets.format.color",
                            choices: OfficeFormatControls.colors.map { ($0.name, $0.hex) }, current: format.color,
                            enabled: model.canFormat("home.fontColor")) { model.setFontColor($0) }
        }
    }

    // MARK: Cell

    private var cellTab: some View {
        let format = model.format
        return VStack(alignment: .leading, spacing: 14) {
            SheetsSwatchRow(title: AppLocalized("Fill Color"), id: "sheets.format.fill", choices: SheetFormats.fills.map { ($0.name, $0.hex) },
                            current: format.fill, enabled: model.canFormat("home.fillColor")) { model.setFill($0) }
            group(AppLocalized("Borders")) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(SheetFormats.Border.allCases, id: \.self) { border in
                            OfficeFormatControls.toggleButton(SheetsFormatSymbols.border(border), SheetsFormatWords.border(border),
                                                              id: "sheets.format.border.\(border.preset)", on: false, isToggle: false,
                                                              enabled: model.canFormat("home.borders"), palette: palette) { model.setBorders(border) }
                        }
                    }
                }
            }
            group(AppLocalized("Alignment")) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(SheetFormats.Align.allCases, id: \.self) { align in
                            if align == .top { Spacer().frame(width: 8) }
                            OfficeFormatControls.toggleButton(SheetsFormatSymbols.align(align), SheetsFormatWords.align(align),
                                                              id: "sheets.format.align.\(align.rawValue)", on: align.isOn(format),
                                                              enabled: model.canFormat(align.command), palette: palette) { model.align(align) }
                        }
                        Spacer().frame(width: 8)
                        OfficeFormatControls.toggleButton(SheetsFormatSymbols.toggle(.wrap), SheetsFormatWords.toggle(.wrap),
                                                          id: "sheets.format.wrap", on: format.wrap,
                                                          enabled: model.canFormat("home.wrapText"), palette: palette) { model.toggle(.wrap) }
                    }
                }
            }
            HStack(spacing: 8) {
                SenkoToolRow(AppLocalized("Merge Cells"), symbol: SheetsFormatSymbols.tool(.merge)) { model.merge() }
                    .disabled(!(model.canMerge && model.canFormat("home.mergeCells")))
                    .accessibilityIdentifier("sheets.format.merge")
                SenkoToolRow(AppLocalized("Unmerge Cells"), symbol: SheetsFormatSymbols.unmerge) { model.unmerge() }
                    .disabled(!(model.canUnmerge && model.canFormat("home.unmergeCells")))
                    .accessibilityIdentifier("sheets.format.unmerge")
            }
            sizeRow(.row)
            sizeRow(.column)
            HStack(spacing: 8) {
                SenkoToolRow(AppLocalized("Auto-fit Row Height"), symbol: SheetsFormatSymbols.tool(.autofitRows)) { model.autofitRows() }
                    .disabled(!model.canFormat("home.autofitRowHeight"))
                    .accessibilityIdentifier("sheets.format.autofitrows")
                SenkoToolRow(AppLocalized("Auto-fit Column Width"), symbol: SheetsFormatSymbols.tool(.autofitColumns)) { model.autofitColumns() }
                    .disabled(!model.canFormat("home.autofitColumnWidth"))
                    .accessibilityIdentifier("sheets.format.autofitcolumns")
            }
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            content()
        }
    }

    /// "Row Height   − [15 pt] +": the steppers move 1 pt; the value opens a field for any size.
    private func sizeRow(_ kind: SheetsSizeSheet.Kind) -> some View {
        let row = kind == .row
        let points = row ? model.rowHeightPoints : model.columnWidthPoints
        let range = row ? SheetFormats.rowPoints : SheetFormats.columnPoints
        let enabled = model.canFormat(row ? "home.rowHeight" : "home.columnWidth")
        let id = row ? "sheets.format.rowheight" : "sheets.format.columnwidth"
        let name = kind.title
        let value = String(format: AppLocalized("%@ pt"), SheetFormats.pointsText(points))
        func set(_ next: Double) {
            let clamped = min(range.upperBound, max(range.lowerBound, next))
            if row { model.setRowHeight(clamped) } else { model.setColumnWidth(clamped) }
        }
        return HStack(spacing: 6) {
            Text(name).frame(maxWidth: .infinity, alignment: .leading)
            OfficeFormatControls.toggleButton("minus", row ? AppLocalized("Decrease Row Height") : AppLocalized("Decrease Column Width"),
                                              id: id + ".smaller", on: false, isToggle: false, enabled: enabled && points > 0,
                                              palette: palette) { set(points - 1) }
            Button { sizing = kind } label: {
                Text(value)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .frame(minWidth: 84, minHeight: 44)
                    .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .accessibilityLabel(name)
            .accessibilityValue(value)
            .accessibilityIdentifier(id + ".value")
            OfficeFormatControls.toggleButton("plus", row ? AppLocalized("Increase Row Height") : AppLocalized("Increase Column Width"),
                                              id: id + ".larger", on: false, isToggle: false, enabled: enabled,
                                              palette: palette) { set(points + 1) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    // MARK: Number

    private var numberTab: some View {
        let current = SheetNumberFormats.category(model.cellFormat.numberCode, money: model.money)
        let enabled = model.canFormat("home.numberFormat")
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(SheetNumberFormats.Category.allCases, id: \.self) { category in
                let selected = current == category
                Button {
                    if category == .custom { customOpen = true } else { model.setNumberFormat(category) }
                } label: {
                    HStack(spacing: 8) {
                        Text(category.title)
                            .foregroundStyle(selected ? SenkoColor.ember : SenkoColor.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let example = model.numberExamples[category] {
                            Text(example)
                                .foregroundStyle(SenkoColor.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: 180, alignment: .trailing)
                                .accessibilityIdentifier("sheets.format.number.\(category.rawValue).example")
                        }
                        if selected { Image(systemName: "checkmark").foregroundStyle(SenkoColor.ember) }
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 48)
                    .background(selected ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : .clear, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("sheets.format.number.\(category.rawValue)")
            }
            if customOpen || current == .custom {
                SheetsCustomCodeField(model: model)
                    .padding(.top, 8)
            }
        }
        .task(id: ExampleKey(cell: model.selection, value: model.cellValue, code: model.cellFormat.numberCode)) { model.loadExamples() }
    }
}

/// What the Number examples depend on: they are read again when it changes.
struct ExampleKey: Equatable {
    var cell: SheetCell
    var value: SheetCellValue?
    var code: String
}

/// The font menu (Docs' fonts) on a field showing the active cell's font.
// style: exception (System alerts, menus and lists: a system Menu of fonts on the shared format field; draws no look of its own)
struct SheetsFontMenu: View {
    @Bindable var model: SheetsDocumentModel
    let id: String
    var minWidth: CGFloat
    /// The ribbon's minimum width (the field grows with its text up to 200); nil: the sheet's field.
    var width: CGFloat?

    var body: some View {
        let name = model.displayedFont ?? AppLocalized("Default")
        Menu {
            ForEach(OfficeFormatControls.fonts, id: \.self) { font in
                Button { model.setFont(font) } label: {
                    // style: exception (Document and canvas content: each font's name shown in its own face, the font being chosen)
                    Text(font ?? AppLocalized("Default")).font(.custom(font ?? "", size: 17, relativeTo: .body))
                }
            }
        } label: {
            OfficeFormatControls.fieldLabel(name, minWidth: minWidth, width: width, cap: width == nil ? nil : OfficeFormatControls.fontFieldMax,
                                            palette: .sheets)
                .opacity(model.canFormat("home.fontName") ? 1 : SenkoOpacity.disabled)
        }
        .disabled(!model.canFormat("home.fontName"))
        .help(name)
        .accessibilityHint(Text(verbatim: ""))
        .accessibilityLabel(AppLocalized("Font"))
        .accessibilityValue(name)
        .accessibilityIdentifier(id)
    }
}

/// The size menu: the active cell's size; `numberOnly` shows "11" (the ribbon) rather than "11 pt".
// style: exception (System alerts, menus and lists: a system Menu of sizes on the shared format field; draws no look of its own)
struct SheetsSizeMenu: View {
    @Bindable var model: SheetsDocumentModel
    let id: String
    var width: CGFloat?
    var numberOnly = false

    var body: some View {
        let points = model.displayedPoints
        let spoken = points.map { AppLocalized("\($0) pt") } ?? AppLocalized("Default")
        Menu {
            Button(AppLocalized("Default")) { model.setFontSize(nil) }
            ForEach(OfficeFormatControls.sizes, id: \.self) { size in
                Button(String(size)) { model.setFontSize(Double(size)) }
            }
        } label: {
            OfficeFormatControls.fieldLabel(points.map { numberOnly ? String($0) : AppLocalized("\($0) pt") } ?? AppLocalized("Size"),
                                            minWidth: width ?? 96, width: width, palette: .sheets)
                .opacity(model.canFormat("home.fontSize") ? 1 : SenkoOpacity.disabled)
        }
        .disabled(!model.canFormat("home.fontSize"))
        .accessibilityLabel(AppLocalized("Size"))
        .accessibilityValue(spoken)
        .accessibilityIdentifier(id)
    }
}

/// The phone sheet's size: − [11 pt] +, the field a menu of sizes.
struct SheetsSizeStepper: View {
    @Bindable var model: SheetsDocumentModel

    var body: some View {
        let points = model.displayedPoints ?? 11
        let enabled = model.canFormat("home.fontSize")
        HStack(spacing: 4) {
            OfficeFormatControls.toggleButton("minus", AppLocalized("Smaller"), id: "sheets.format.size.smaller", on: false, isToggle: false,
                                              enabled: enabled && points > 1, palette: .sheets) { model.setFontSize(Double(max(1, points - 1))) }
            SheetsSizeMenu(model: model, id: "sheets.format.size", width: nil)
            OfficeFormatControls.toggleButton("plus", AppLocalized("Larger"), id: "sheets.format.size.larger", on: false, isToggle: false,
                                              enabled: enabled && points < 409, palette: .sheets) { model.setFontSize(Double(points + 1)) }
        }
    }
}

/// A row of colour swatches (the phone sheet): a title, then a circle per colour; the current one ringed.
struct SheetsSwatchRow: View {
    let title: String
    let id: String
    let choices: [(name: String, hex: String?)]
    let current: String?
    let enabled: Bool
    let pick: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
                        let selected = choice.hex?.uppercased() == current?.uppercased()
                        Button { pick(choice.hex) } label: {
                            ZStack {
                                Circle().fill(sheetsColor(choice.hex).map(Color.init) ?? SenkoColor.raised)
                                Circle().stroke(SenkoColor.line, lineWidth: SenkoBorder.regular)
                                if choice.hex == nil { Image(systemName: "circle.slash").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.secondary) }
                                if selected { Circle().stroke(SenkoColor.ember, lineWidth: SenkoBorder.strong).padding(-4) }
                            }
                            .frame(width: 32, height: 32)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(choice.name)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("\(id).\(choice.hex ?? "none")")
                    }
                }
            }
            .disabled(!enabled)
            .opacity(enabled ? 1 : SenkoOpacity.disabled)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }
}

/// Custom's code field: the active cell's code to start with; Apply sends it as typed; a refusal shows
/// under it, whenever it comes (the field tells the model it is on screen).
struct SheetsCustomCodeField: View {
    @Bindable var model: SheetsDocumentModel
    /// Runs before the code is sent (the ribbon's dialog records what it waits for).
    var onApply: () -> Void = {}
    @State private var code: String?

    var body: some View {
        let text = Binding(get: { code ?? model.cellFormat.numberCode }, set: {
            code = $0
            model.customError = nil
        })
        VStack(alignment: .leading, spacing: 8) {
            TextField(AppLocalized("Format code"), text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit(apply)
                .senkoType(.body).foregroundStyle(SenkoColor.ink)
                .padding(.horizontal, SenkoSpace.s12)
                .frame(minHeight: 44)
                .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).stroke(model.customError == nil ? .clear : SenkoColor.ember, lineWidth: SenkoBorder.strong))
                .accessibilityLabel(AppLocalized("Format code"))
                .accessibilityIdentifier("sheets.format.custom.field")
            if let error = model.customError {
                Text(error.isEmpty ? SheetsFormatWords.refused : error)
                    .senkoType(.footnote)
                    .foregroundStyle(SenkoColor.ember)
                    .accessibilityIdentifier("sheets.format.custom.error")
            }
            HStack {
                Spacer()
                Button(action: apply) { Label(AppLocalized("Apply"), systemImage: "checkmark") }
                    .buttonStyle(.senko(.primary, size: .compact))
                    .fixedSize()
                    .disabled((code ?? model.cellFormat.numberCode).trimmingCharacters(in: .whitespaces).isEmpty || !model.canFormat("home.numberFormat"))
                    .accessibilityIdentifier("sheets.format.custom.apply")
            }
        }
        .onAppear { model.customField(shown: true) }
        .onDisappear { model.customField(shown: false) }
    }

    private func apply() {
        let value = code ?? model.cellFormat.numberCode
        guard !value.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        onApply()
        model.setNumberFormat(.custom, custom: value)
    }
}

/// The ribbon's Custom…: the code field in a sheet. It closes when GridCraft took the code (the
/// model's count of taken codes moved past the one at Apply), after U-3 and a busy lane alike; a
/// refusal stays under the field, and Cancel on U-3 leaves it open.
struct SheetsCustomFormatSheet: View {
    @Bindable var model: SheetsDocumentModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading) {
                SheetsCustomCodeField(model: model) { model.customAwaiting = model.customApplied }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(SenkoColor.surface.ignoresSafeArea())
            .senkoNavigationTitle(Text(AppLocalized("Custom (number format)")))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalized("Close")) {
                        model.customAwaiting = nil
                        dismiss()
                    }
                    .accessibilityIdentifier("sheets.custom.close")
                }
            }
        }
        .presentationDetents([.medium])
        .tint(SenkoColor.ember)
        .accessibilityIdentifier("sheets.custom")
        .onChange(of: model.customDone, initial: true) { _, done in
            if done {
                model.customAwaiting = nil
                dismiss()
            }
        }
    }
}

/// Row Height… / Column Width…: a size in points, checked here (0–409 pt rows, 0–1,790 pt columns).
struct SheetsSizeSheet: View {
    enum Kind: String, Identifiable {
        case row, column
        var id: String { rawValue }
        var title: String { self == .row ? AppLocalized("Row Height") : AppLocalized("Column Width") }
        var range: ClosedRange<Double> { self == .row ? SheetFormats.rowPoints : SheetFormats.columnPoints }
    }

    let kind: Kind
    let onApply: (Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var invalid = false
    @FocusState private var focused: Bool

    init(kind: Kind, points: Double, onApply: @escaping (Double) -> Void) {
        self.kind = kind
        self.onApply = onApply
        _text = State(initialValue: SheetFormats.pointsText(points))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField(String(format: AppLocalized("%@, in points"), kind.title), text: $text)
                            .keyboardType(.decimalPad).keepsLeftToRight()
                            .focused($focused)
                            .onChange(of: text) { _, _ in invalid = false }
                            .accessibilityIdentifier("sheets.size.field")
                        Text(verbatim: "pt").foregroundStyle(SenkoColor.secondary)
                    }
                } footer: {
                    if invalid {
                        Text(String(format: AppLocalized("Enter a size in points, up to %lld."), Int(kind.range.upperBound)))
                            .foregroundStyle(SenkoColor.ember)
                            .accessibilityIdentifier("sheets.size.error")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text(kind.title))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("sheets.size.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalized("Apply"), action: apply).accessibilityIdentifier("sheets.size.apply")
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
        .tint(SenkoColor.ember)
    }

    private func apply() {
        guard let points = SheetFormats.parsePoints(text, range: kind.range) else {
            invalid = true
            return
        }
        onApply(points)
        dismiss()
    }
}

// MARK: The ribbon

/// Wide windows (tabs by the user's decision of 2026-10-13): Docs' ribbon, its tab strip over the open
/// tab's row (OfficeRibbonRow), above the formula bar. Home holds Clipboard, Font, Alignment and Number;
/// Cells inserts and deletes rows, columns and sheets and sizes them; Data sorts, filters, fills and
/// clears. Groups collapse into More through OfficeRibbonFit.
struct SheetsRibbon: View {
    @Bindable var model: SheetsDocumentModel
    @Binding var tab: SheetRibbon.Tab
    let onDeleteSheet: () -> Void
    /// U-3's Edit a Copy (the Custom… sheet hosts the prompt while it is up).
    var editCopy: () async -> Void = {}
    @State private var width: CGFloat = 0
    @State private var sizing: SheetsSizeSheet.Kind?
    @State private var customOpen = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        OfficeOfferedWidth {
            VStack(alignment: .leading, spacing: 2) {
                OfficeRibbonTabRow {
                    OfficeRibbonTabStrip(tabs: SheetRibbon.Tab.allCases.map { .init(id: "sheets.ribbon.tab.\($0.rawValue)", title: $0.title) },
                                         selected: "sheets.ribbon.tab.\(tab.rawValue)", stripID: "sheets.ribbon.tabs", sizesToTitles: true) { id in
                        if let picked = SheetRibbon.Tab.allCases.first(where: { "sheets.ribbon.tab.\($0.rawValue)" == id }) { tab = picked }
                    }
                    .frame(height: OfficeRibbonTabRow<EmptyView, EmptyView>.height)
                } trailing: {
                    // Ask Senko at the tab row's end on every tab, as in Docs and Slides (the editors' shared shell).
                    SenkoAskPill(working: model.askMinimized && model.askWorking) { model.openAsk(withSelection: false) }
                        .disabled(!model.isOpen)
                        .accessibilityAddTraits(model.askOpen ? .isSelected : [])
                        .accessibilityIdentifier("sheets.ribbon.ask")
                }
                OfficeRibbonRow(groups: SheetRibbon.groups(tab), available: width - CGFloat(SheetRibbon.rowPadding),
                                height: typeSize > .large ? 64 : 56, moreID: "sheets.ribbon.more", resetKey: tab) { tool in
                    SheetsRibbonTool(model: model, tool: tool, onSize: { sizing = $0 }, onCustom: {
                        model.resetCustom()
                        customOpen = true
                    }, onDeleteSheet: onDeleteSheet)
                } overflow: { tools in
                    OfficeFlowLayout(spacing: 8) {
                        ForEach(tools, id: \.self) { tool in
                            SheetsRibbonTool(model: model, tool: tool, onSize: { sizing = $0 }, onCustom: {
                                model.resetCustom()
                                customOpen = true
                            }, onDeleteSheet: onDeleteSheet)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: 420)
                    .background(SenkoColor.surface)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("sheets.ribbon.moreMenu")
                }
            }
            .padding(.horizontal, CGFloat(SheetRibbon.rowPadding / 2))
            .padding(.top, 2)
            .padding(.bottom, 6)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if width != $0 { width = $0 } }
        // `paper`, as the editors' header around it (its own bounds only: the header fills up to the top and beside Duo's rail).
        .background { SenkoColor.paper }
        .foregroundStyle(SenkoColor.ink)
        .tint(SenkoColor.ember)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheets.ribbon")
        .modifier(SheetsToolSheets(model: model, sizing: $sizing, customOpen: $customOpen, editCopy: editCopy))
    }
}

/// What a ribbon tool presents (the ribbon's and the folded tool bar's sheets): the row height or column width field,
/// applied once it has gone (U-3 may ask then), and the Custom… number format.
struct SheetsToolSheets: ViewModifier {
    @Bindable var model: SheetsDocumentModel
    @Binding var sizing: SheetsSizeSheet.Kind?
    @Binding var customOpen: Bool
    var editCopy: () async -> Void
    @State private var pendingSize: (kind: SheetsSizeSheet.Kind, points: Double)?

    func body(content: Content) -> some View {
        content
            .sheet(item: $sizing, onDismiss: {
                guard let pending = pendingSize else { return }
                pendingSize = nil
                if pending.kind == .row { model.setRowHeight(pending.points) } else { model.setColumnWidth(pending.points) }
            }) { kind in
                SheetsSizeSheet(kind: kind, points: kind == .row ? model.rowHeightPoints : model.columnWidthPoints) { points in
                    pendingSize = (kind, points)
                }
            }
            .sheet(isPresented: $customOpen) {
                SheetsCustomFormatSheet(model: model)
                    .modifier(SheetsPromptHost(model: model, editCopy: editCopy))
            }
    }
}

/// The folded shell's tools for one bottom tool bar tab (Cells, Data, Insert): the ribbon's controls for it, group by
/// group, in a sheet over the grid, which stays usable above it.
struct SheetsToolsSheet: View {
    enum Kind: String, Identifiable {
        case cells, data, insert
        var id: String { rawValue }

        var title: String {
            switch self {
            case .cells: AppLocalized("Cells")
            case .data: AppLocalized("Data")
            case .insert: AppLocalized("Insert")
            }
        }

        /// The ribbon tab's groups; Insert gathers the inserts from Cells and Data.
        var groups: [[SheetRibbon.Tool]] {
            switch self {
            case .cells: SheetRibbon.groups(.cells)
            case .data: SheetRibbon.groups(.data).filter { $0 != [.insert] }
            case .insert: [[.insertRows, .insertColumns], [.insertSheet], [.insert]]
            }
        }

        /// Data also holds the Analyze tab's tools, under their own heading.
        var more: (title: String, groups: [[SheetRibbon.Tool]])? {
            self == .data ? (SheetRibbon.Tab.analyze.title, SheetRibbon.groups(.analyze)) : nil
        }
    }

    @Bindable var model: SheetsDocumentModel
    let kind: Kind
    let onDeleteSheet: () -> Void
    var editCopy: () async -> Void = {}
    @State private var sizing: SheetsSizeSheet.Kind?
    @State private var customOpen = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SenkoSpace.s16) {
                Text(kind.title).senkoType(.headline).foregroundStyle(SenkoColor.ink)
                    .accessibilityAddTraits(.isHeader)
                groups(kind.groups)
                if let more = kind.more {
                    Text(more.title).senkoType(.headline).foregroundStyle(SenkoColor.ink)
                        .accessibilityAddTraits(.isHeader)
                    groups(more.groups)
                }
            }
            .padding(SenkoSpace.s20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SenkoColor.paper)
        .foregroundStyle(SenkoColor.ink)
        .tint(SenkoColor.ember)
        .presentationDetents([.height(280), .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .height(280)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheets.tools." + kind.rawValue)
        .modifier(SheetsToolSheets(model: model, sizing: $sizing, customOpen: $customOpen, editCopy: editCopy))
        // The Analyze tools' sheets and prompts show over this sheet while it is up.
        .modifier(SheetsToolsPresentations(model: model, level: 1, editCopy: editCopy))
        .modifier(SheetsPromptHost(model: model, editCopy: editCopy))
        .onAppear { model.tools.hostedBySheet = true }
        .onDisappear { model.tools.hostedBySheet = false }
    }

    private func groups(_ groups: [[SheetRibbon.Tool]]) -> some View {
        ForEach(Array(groups.enumerated()), id: \.offset) { _, tools in
            OfficeFlowLayout(spacing: SenkoSpace.s8) {
                ForEach(tools, id: \.self) { tool in
                    SheetsRibbonTool(model: model, tool: tool, onSize: { sizing = $0 }, onCustom: {
                        model.resetCustom()
                        customOpen = true
                    }, onDeleteSheet: onDeleteSheet)
                }
            }
        }
    }
}

/// One ribbon control, drawn at its declared width (SheetRibbon.Tool.width); the font and size fields
/// grow with their text.
struct SheetsRibbonTool: View {
    @Bindable var model: SheetsDocumentModel
    let tool: SheetRibbon.Tool
    let onSize: (SheetsSizeSheet.Kind) -> Void
    let onCustom: () -> Void
    let onDeleteSheet: () -> Void
    private let palette = OfficeFormatPalette.sheets

    var body: some View {
        let format = model.format
        let enabled = model.canUse(tool)
        let words = SheetsFormatWords.tool(tool)
        switch tool {
        case .cut, .copy:
            OfficeFormatControls.toggleButton(SheetsFormatSymbols.tool(tool), words.name, id: tool.id, on: false, isToggle: false,
                                              enabled: model.isEnabled(tool == .cut ? .cut : .copy), palette: palette) {
                model.perform(tool == .cut ? .cut : .copy)
            }
        case .paste:
            menu(enabled: model.isEnabled(.paste) || model.isEnabled(.pasteValues)) {
                // The system's paste button: it reads the clipboard without the "Allow Paste" question.
                PasteButton(payloadType: String.self) { strings in
                    Task { @MainActor in model.paste(text: strings.joined(separator: "\n")) }
                }
                .disabled(!model.isEnabled(.paste))
                .accessibilityIdentifier(tool.id + ".paste")
                Button { model.perform(.pasteValues) } label: { Label(AppLocalized("Paste Values"), systemImage: "list.clipboard") }
                    .disabled(!model.commands.isEnabled("edit.pasteSpecial"))
                    .accessibilityIdentifier(tool.id + ".values")
            }
        case .font:
            SheetsFontMenu(model: model, id: tool.id, minWidth: CGFloat(SheetRibbon.fontField), width: CGFloat(SheetRibbon.fontField))
        case .size:
            SheetsSizeMenu(model: model, id: tool.id, width: CGFloat(SheetRibbon.sizeField), numberOnly: true)
        case .bold, .italic:
            let toggle: SheetFormats.Toggle = tool == .bold ? .bold : .italic
            OfficeFormatControls.toggleButton(SheetsFormatSymbols.toggle(toggle), words.name, id: tool.id, on: toggle.isOn(format),
                                              enabled: enabled, palette: palette) { model.toggle(toggle) }
        case .underline:
            // R5: the items show their on state (a ticked toggle), and the button is lit while either is on.
            let toggles = [SheetFormats.Toggle.underline, .strike]
            menu(symbol: format.strike && !format.underline ? "strikethrough" : "underline", enabled: enabled,
                 on: SheetRibbon.isOn(tool, format), value: SheetRibbon.onWords(tool, format)) {
                ForEach(toggles, id: \.self) { toggle in
                    Toggle(isOn: Binding(get: { toggle.isOn(format) }, set: { _ in model.toggle(toggle) })) {
                        Label(SheetsFormatWords.toggle(toggle), systemImage: SheetsFormatSymbols.toggle(toggle))
                    }
                    .disabled(!model.canFormat(toggle.command))
                    .accessibilityIdentifier(tool.id + "." + toggle.rawValue)
                }
            }
        case .fontColor, .fillColor:
            let font = tool == .fontColor
            let choices = font ? OfficeFormatControls.colors.map { ($0.name, $0.hex) } : SheetFormats.fills.map { ($0.name, $0.hex) }
            Menu {
                ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
                    Button { font ? model.setFontColor(choice.1) : model.setFill(choice.1) } label: {
                        Label(choice.0, systemImage: choice.1 == nil ? "circle.slash" : "circle.fill")
                    }
                    .tint(sheetsColor(choice.1).map(Color.init) ?? SenkoColor.secondary)
                }
            } label: {
                OfficeFormatControls.swatchLabel(font ? "textformat" : "paintbrush", color: sheetsColor(font ? format.color : format.fill),
                                                 label: words.name, palette: palette)
                    .opacity(enabled ? 1 : 0.4)
            }
            .disabled(!enabled)
            .accessibilityLabel(words.name)
            .accessibilityIdentifier(tool.id)
        case .borders:
            menu(enabled: enabled) {
                ForEach(SheetFormats.Border.allCases, id: \.self) { border in
                    Button { model.setBorders(border) } label: { Label(SheetsFormatWords.border(border), systemImage: SheetsFormatSymbols.border(border)) }
                        .accessibilityIdentifier(tool.id + "." + border.preset)
                }
            }
        case .align:
            // The icon is the active cell's horizontal alignment; the items tick what the cell has.
            // R5: the button is lit while Wrap Text is on; every item shows its on state.
            let current = [SheetFormats.Align.left, .center, .right].first { $0.isOn(format) } ?? .left
            menu(symbol: SheetsFormatSymbols.align(current), enabled: enabled, on: SheetRibbon.isOn(tool, format),
                 value: SheetRibbon.onWords(tool, format)) {
                ForEach(SheetFormats.Align.allCases, id: \.self) { align in
                    Toggle(isOn: Binding(get: { align.isOn(format) }, set: { _ in model.align(align) })) {
                        Label(SheetsFormatWords.align(align), systemImage: SheetsFormatSymbols.align(align))
                    }
                    .disabled(!model.canFormat(align.command))
                    .accessibilityIdentifier(tool.id + "." + align.rawValue)
                }
                Divider()
                Toggle(isOn: Binding(get: { format.wrap }, set: { _ in model.toggle(.wrap) })) {
                    Label(SheetsFormatWords.toggle(.wrap), systemImage: SheetsFormatSymbols.toggle(.wrap))
                }
                .disabled(!model.canFormat("home.wrapText"))
                .accessibilityIdentifier(tool.id + ".wrap")
            }
        case .merge:
            menu(enabled: enabled) {
                Button { model.merge() } label: { Label(AppLocalized("Merge Cells"), systemImage: SheetsFormatSymbols.tool(.merge)) }
                    .disabled(!(model.canMerge && model.canFormat("home.mergeCells")))
                    .accessibilityIdentifier(tool.id + ".merge")
                Button { model.unmerge() } label: { Label(AppLocalized("Unmerge Cells"), systemImage: SheetsFormatSymbols.unmerge) }
                    .disabled(!(model.canUnmerge && model.canFormat("home.unmergeCells")))
                    .accessibilityIdentifier(tool.id + ".unmerge")
            }
        case .numberFormat:
            numberMenu(enabled: enabled)
        case .insertRows: labelled(enabled) { model.perform(.insertRows) }
        case .deleteRows: labelled(enabled) { model.perform(.deleteRows) }
        case .insertColumns: labelled(enabled) { model.perform(.insertColumns) }
        case .deleteColumns: labelled(enabled) { model.perform(.deleteColumns) }
        case .insertSheet: labelled(enabled && model.canAddSheets) { model.addSheet() }
        case .deleteSheet: labelled(enabled && model.canDeleteSheet(model.sheet)) { onDeleteSheet() }
        case .rowHeight: labelled(enabled) { onSize(.row) }
        case .columnWidth: labelled(enabled) { onSize(.column) }
        case .autofitRows: labelled(enabled) { model.autofitRows() }
        case .autofitColumns: labelled(enabled) { model.autofitColumns() }
        case .sortAscending: labelled(enabled) { model.perform(.sortAscending) }
        case .sortDescending: labelled(enabled) { model.perform(.sortDescending) }
        case .filter: labelled(enabled) { model.perform(.filter) }
        case .fillDown: labelled(enabled) { model.perform(.fillDown) }
        case .fillRight: labelled(enabled) { model.perform(.fillRight) }
        case .fillSeries: labelled(enabled && model.canFillSeries) { model.requestFillSeries() }
        case .clearContents: labelled(enabled) { model.perform(.clearContents) }
        case .clearFormats: labelled(enabled) { model.clearFormats() }
        case .clearAll: labelled(enabled) { model.clearAll() }
        case .insert:
            menu(enabled: enabled) {
                Button { model.requestInsertChart() } label: { Label(AppLocalized("Chart…"), systemImage: "chart.bar") }
                    .disabled(!model.commands.isEnabled("insert.chart"))
                    .accessibilityIdentifier(tool.id + ".chart")
                Button { model.insertPivotTable() } label: { Label(AppLocalized("PivotTable…"), systemImage: "tablecells.badge.ellipsis") }
                    .disabled(!model.commands.isEnabled("insert.pivotTable"))
                    .accessibilityIdentifier(tool.id + ".pivot")
            }
        case .totals: labelled(enabled) { model.requestTotals() }
        case .toNumbers: labelled(enabled) { model.convertToNumbers() }
        case .precedents, .dependents:
            // Reads: allowed while Ask Senko holds the sheet.
            let kind: SheetTools.Arrow.Kind = tool == .precedents ? .precedent : .dependent
            labelledMenu(model.isOpen && SheetRibbon.enabled(tool, model.commands)) {
                Button { model.trace(kind) } label: {
                    Label(tool == .precedents ? AppLocalized("Trace Precedents") : AppLocalized("Trace Dependents"), systemImage: "arrow.triangle.branch")
                }
                .disabled(!model.commands.isEnabled(tool.commands[0]))
                .accessibilityIdentifier(tool.id + ".trace")
                Button { model.goTo(kind) } label: {
                    Label(tool == .precedents ? AppLocalized("Go to Precedents") : AppLocalized("Go to Dependents"), systemImage: "scope")
                }
                .disabled(!model.commands.isEnabled(tool.commands[1]))
                .accessibilityIdentifier(tool.id + ".goTo")
            }
        case .traceError: labelled(model.isOpen && SheetRibbon.enabled(tool, model.commands)) { model.trace(.error) }
        case .removeArrows: labelled(model.isOpen && model.tools.trace != nil) { model.removeArrows() }
        case .outline: labelled(enabled) { model.tools.outlineOpen = true }
        case .pickList: labelled(enabled) { model.requestPickList() }
        case .moveCells: labelled(enabled) { model.requestMove() }
        case .solver: labelled(enabled) { model.requestSolver() }
        }
    }

    /// A labelled control that opens a menu (Precedents ▾, Dependents ▾): the labelled button's look.
    private func labelledMenu<Content: View>(_ enabled: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        let words = SheetsFormatWords.tool(tool)
        return Menu { content() } label: {
            VStack(spacing: 3) {
                HStack(spacing: 1) {
                    Image(systemName: SheetsFormatSymbols.tool(tool)).senkoIcon(SenkoIconSize.control, weight: .medium).foregroundStyle(palette.accent)
                    Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(palette.secondary)
                }
                .frame(height: 20)
                Text(words.short)
                    .senkoType(.micro)
                    .foregroundStyle(palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .senkoFit(.slight)
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
            .frame(width: CGFloat(SheetRibbon.labelled), height: 52)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : SenkoOpacity.disabled)
        }
        .disabled(!enabled)
        .accessibilityLabel(words.name)
        .accessibilityIdentifier(tool.id)
    }

    /// A control that opens a menu: its icon and ▾, 48 points wide; its name is what VoiceOver reads.
    /// `on` lights the button (a format inside it is on); `value` is what VoiceOver reads as on.
    private func menu<Content: View>(symbol: String? = nil, enabled: Bool, on: Bool = false, value: String = "",
                                     @ViewBuilder _ content: () -> Content) -> some View {
        let name = SheetsFormatWords.tool(tool).name
        return Menu { content() } label: {
            HStack(spacing: 1) {
                Image(systemName: symbol ?? SheetsFormatSymbols.tool(tool)).senkoIcon(SenkoIconSize.control, weight: .medium)
                Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(palette.secondary)
            }
            .foregroundStyle(on ? palette.accent : palette.ink)
            .frame(width: CGFloat(SheetRibbon.menu), height: 44)
            .background(on ? palette.accent.opacity(SenkoOpacity.toneFill) : palette.field, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .opacity(enabled ? 1 : SenkoOpacity.disabled)
        }
        .disabled(!enabled)
        .accessibilityLabel(name)
        .accessibilityValue(value)
        .accessibilityIdentifier(tool.id)
    }

    /// Number: a compact icon menu, read as "Number Format, ‹the active cell's category›"; its menu lists
    /// each category with its example (the current one ticked), then Custom….
    private func numberMenu(enabled: Bool) -> some View {
        let current = SheetNumberFormats.category(model.cellFormat.numberCode, money: model.money)
        return Menu {
            ForEach(SheetNumberFormats.Category.allCases, id: \.self) { category in
                Button {
                    if category == .custom { onCustom() } else { model.setNumberFormat(category) }
                } label: {
                    if category == .custom {
                        Text(AppLocalized("Custom…"))
                    } else {
                        Text(category.title)
                        if let example = model.numberExamples[category] { Text(example) }
                    }
                    if current == category { Image(systemName: "checkmark") }
                }
                .accessibilityIdentifier(tool.id + "." + category.rawValue)
            }
        } label: {
            HStack(spacing: 1) {
                Image(systemName: "number").senkoIcon(SenkoIconSize.control, weight: .medium)
                Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(palette.secondary)
            }
            .foregroundStyle(palette.ink)
            .frame(width: CGFloat(SheetRibbon.menu), height: 44)
            .background(palette.field, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .opacity(enabled ? 1 : SenkoOpacity.disabled)
        }
        .disabled(!enabled)
        .accessibilityLabel(AppLocalized("Number Format"))
        .accessibilityValue(current.title)
        .accessibilityIdentifier(tool.id)
        .onAppear { model.loadExamples() }
        .onChange(of: ExampleKey(cell: model.selection, value: model.cellValue, code: model.cellFormat.numberCode)) { _, _ in model.loadExamples() }
    }

    /// A Cells or Data control: its icon over a short label, 72 points wide; VoiceOver reads the full name.
    private func labelled(_ enabled: Bool, action: @escaping () -> Void) -> some View {
        let words = SheetsFormatWords.tool(tool)
        return Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: SheetsFormatSymbols.tool(tool))
                    .senkoIcon(SenkoIconSize.control, weight: .medium)
                    .foregroundStyle(palette.accent)
                    .frame(height: 20)
                Text(words.short)
                    .senkoType(.micro)
                    .foregroundStyle(palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .senkoFit(.slight)
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
            .frame(width: CGFloat(SheetRibbon.labelled), height: 52)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : SenkoOpacity.disabled)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .disabled(!enabled)
        .accessibilityLabel(words.name)
        .accessibilityIdentifier(tool.id)
    }
}
