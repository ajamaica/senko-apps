import SwiftUI

/// The tool panel's controls (`DocsPanel`), one builder each (design spec §3 "Ribbon controls"): the panel lays
/// them out in its groups, and the ribbon in one row per tab, so the ids, labels, states and model calls
/// are shared. Every button runs `model.perform(…)` where a command exists (plan ruling 8), or the
/// model's own call (font, size, colors, numbering, the inserts, the table commands).
@MainActor
struct OfficeFormatControls {
    enum Style { case sheet, ribbon }

    enum Item: Hashable {
        case font, size, bold, italic, underline, strike, superscript, `subscript`, highlight, color, clear
        case alignLeft, alignCenter, alignRight, justify, bullets, numbering, outdent, indent
        case insertTable, photo, camera, files, pageBreak
        /// A paragraph style of the gallery; nil is Normal.
        case style(String?)
        case table(OfficeEditorModel.TableCommand)
        /// A tool of DocsTools, by its id.
        case tool(String)
    }

    let model: OfficeEditorModel
    /// The sheet's Insert › Table opens its inline picker through this (the ribbon's has a popover).
    var choosingTable: Binding<Bool> = .constant(false)

    // MARK: Layout data

    /// The groups of a tab, in the sheet's order (Home: font+size | run toggles | highlight+color+clear |
    /// alignment | lists+indent; Insert: one group; Styles: one group of available styles; Table: inserts | deletes).
    static func groups(_ tab: OfficeRibbon.Tab, model: OfficeEditorModel) -> [[Item]] {
        switch tab {
        case .home:
            [[.font, .size], [.bold, .italic, .underline, .strike, .superscript, .subscript], [.highlight, .color, .clear],
             [.alignLeft, .alignCenter, .alignRight, .justify], [.bullets, .numbering, .outdent, .indent]]
        case .insert:
            [[.insertTable, .photo] + (hasCamera ? [.camera] : []) + [.files, .pageBreak], tools(.insert, model)]
        case .styles:
            [model.availableStyles.map { .style($0.id) }]
        case .table:
            [OfficeTableCommands.inserts.map { .table($0.command) }, OfficeTableCommands.deletes.map { .table($0.command) },
             tools(.table, model)].filter { !$0.isEmpty }
        case .layout:
            // The text tools too (effects, underline color, emphasis mark): Home's row is full with the sheet's controls.
            // One group on each of these tabs: what doesn't fit goes to More tool by tool, not a whole group at once.
            [tools(.layout, model) + tools(.home, model)]
        case .review:
            [tools(.review, model)]
        case .view:
            // The tools of the view that is on; the switches between the views are in the Document menu.
            [model.viewOptions.map { .tool($0.id) }]
        case .context:
            [tools(.context, model)]
        }
    }

    static func tools(_ group: DocsToolGroup, _ model: OfficeEditorModel) -> [Item] {
        model.tools(group).map { .tool($0.id) }
    }

    /// The item's accessibility identifier: the sheet's own, and `office.ribbon.table.…` for the
    /// table commands (the cell toolbar may be on screen at the same time).
    static func identifier(_ item: Item) -> String {
        switch item {
        case .font: "office.format.font"
        case .size: "office.format.size"
        case .bold: "office.format.bold"
        case .italic: "office.format.italic"
        case .underline: "office.format.underline"
        case .strike: "office.format.strike"
        case .superscript: "office.format.superscript"
        case .subscript: "office.format.subscript"
        case .highlight: "office.format.highlight"
        case .color: "office.format.color"
        case .clear: "office.format.clear"
        case .alignLeft: "office.format.left" // direction: absolute (asset id for left text alignment, not an SF Symbol)
        case .alignCenter: "office.format.center"
        case .alignRight: "office.format.right" // direction: absolute (asset id for right text alignment, not an SF Symbol)
        case .justify: "office.format.justify"
        case .bullets: "office.format.bullets"
        case .numbering: "office.format.numbering"
        case .outdent: "office.format.outdent"
        case .indent: "office.format.indent"
        case .insertTable: "office.insert.table"
        case .photo: "office.insert.photo"
        case .camera: "office.insert.camera"
        case .files: "office.insert.files"
        case .pageBreak: "office.insert.pagebreak"
        case .style(let id): "office.format.style.\(id ?? "Normal")"
        case .tool(let id): OfficeToolCell.identifier(id)
        case .table(let command):
            "office.ribbon.table." + ((OfficeTableCommands.inserts + OfficeTableCommands.deletes).first { $0.command == command }?.id
                .replacingOccurrences(of: "office.table.", with: "") ?? "\(command)")
        }
    }

    /// Camera only where there is one (not on the simulator).
    static var hasCamera: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    static let fonts: [String?] = [nil, "Aptos", "Calibri", "Arial", "Helvetica Neue", "Georgia",
                                   "Times New Roman", "Courier New", "Avenir Next", "Verdana"]
    static let sizes = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 72]
    static var colors: [(name: String, hex: String?)] {
        [
            (AppLocalized("Automatic"), nil), (AppLocalized("Black"), "000000"), (AppLocalized("Gray"), "595959"),
            (AppLocalized("Red"), "C00000"), (AppLocalized("Orange"), "ED7D31"), (AppLocalized("Gold"), "FFC000"),
            (AppLocalized("Green"), "70AD47"), (AppLocalized("Blue"), "4472C4"), (AppLocalized("Navy"), "1F3864"),
            (AppLocalized("Purple"), "7030A0"),
        ]
    }
    static var highlights: [(name: String, value: String?)] {
        [
            (AppLocalized("None"), nil), (AppLocalized("Yellow"), "yellow"), (AppLocalized("Green"), "green"),
            (AppLocalized("Cyan"), "cyan"), (AppLocalized("Pink"), "magenta"), (AppLocalized("Red"), "red"),
            (AppLocalized("Blue"), "blue"), (AppLocalized("Gray"), "lightGray"),
        ]
    }

    // MARK: Builders

    @ViewBuilder func view(_ item: Item, style: Style) -> some View {
        content(item, style: style)
            .hoverEffect(.highlight)
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: SenkoRadius.md))
    }

    @ViewBuilder private func content(_ item: Item, style: Style) -> some View {
        let format = model.format
        switch item {
        case .font: fontMenu(style)
        case .size: sizeMenu(style)
        case .bold: toggle("bold", AppLocalized("Bold"), item, on: model.traits.contains(.bold)) { model.perform(.bold) }
        case .italic: toggle("italic", AppLocalized("Italic"), item, on: model.traits.contains(.italic)) { model.perform(.italic) }
        case .underline:
            toggle("underline", AppLocalized("Underline"), item, on: model.traits.contains(.underline)) { model.perform(.underline) }
        case .strike:
            toggle("strikethrough", AppLocalized("Strikethrough"), item, on: model.traits.contains(.strike)) { model.perform(.strikethrough) }
        case .superscript:
            toggle("textformat.superscript", AppLocalized("Superscript"), item, on: format.vertAlign == "superscript") {
                model.perform(.superscript)
            }
        case .subscript:
            toggle("textformat.subscript", AppLocalized("Subscript"), item, on: format.vertAlign == "subscript") {
                model.perform(.subscript)
            }
        case .highlight: highlightMenu
        case .color: colorMenu
        case .clear:
            Button { model.clearFormatting() } label: { field(AppLocalized("Clear"), systemImage: "eraser", minWidth: 0) }
                .accessibilityLabel("Clear Formatting")
                .accessibilityIdentifier(Self.identifier(item))
        case .alignLeft:
            toggle("text.alignleft", AppLocalized("Align Left"), item, on: [nil, "left", "start"].contains(format.align)) {
                model.perform(.alignLeft)
            }
        case .alignCenter:
            toggle("text.aligncenter", AppLocalized("Center"), item, on: format.align == "center") { model.perform(.alignCenter) }
        case .alignRight:
            toggle("text.alignright", AppLocalized("Align Right"), item, on: ["right", "end"].contains(format.align)) {
                model.perform(.alignRight)
            }
        case .justify: toggle("text.justify", AppLocalized("Justify"), item, on: format.align == "both") { model.perform(.justify) }
        case .bullets:
            // SPEC rule 9: lists aren't edited in a table cell.
            toggle("list.bullet", AppLocalized("Bullets"), item, on: format.list == .bullet) { model.perform(.bullets) }
                .disabled(!model.canPerform(.bullets))
        case .numbering:
            toggle("list.number", AppLocalized("Numbering"), item, on: format.list == .number) { model.perform(.numbering) }
                .disabled(!model.canPerform(.numbering))
        case .outdent:
            toggle("decrease.indent", AppLocalized("Decrease Indent"), item, on: false, isToggle: false) { model.perform(.outdent) }
                .disabled(!model.canPerform(.outdent))
        case .indent:
            toggle("increase.indent", AppLocalized("Increase Indent"), item, on: false, isToggle: false) { model.perform(.indent) }
                .disabled(!model.canPerform(.indent))
        case .insertTable:
            if style == .ribbon {
                OfficeRibbonTableButton(model: model, label: insertLabel(AppLocalized("Table"), symbol: "tablecells", style: style, id: Self.identifier(item)))
                    .accessibilityIdentifier(Self.identifier(item))
            } else {
                insertButton(AppLocalized("Table"), symbol: "tablecells", item, style: style) { choosingTable.wrappedValue.toggle() }
            }
        case .photo:
            insertButton(AppLocalized("Photo"), symbol: "photo.on.rectangle", item, style: style) { model.pictureRequest = .photos }
        case .camera: insertButton(AppLocalized("Camera"), symbol: "camera", item, style: style) { model.pictureRequest = .camera }
        case .files: insertButton(AppLocalized("Files"), symbol: "folder", item, style: style) { model.pictureRequest = .files }
        case .pageBreak:
            insertButton(AppLocalized("Page Break"), symbol: "rectangle.split.1x2", item, style: style) { model.insertPageBreak() }
        case .style(let id): styleButton(id, style: style)
        case .table(let command): tableButton(command)
        case .tool(let id):
            if let tool = DocsTools.tool(id, model.toolInput) { OfficeToolCell(model: model, tool: tool, style: style) }
        }
    }

    // MARK: Home

    private func fontMenu(_ style: Style) -> some View {
        Menu {
            ForEach(Self.fonts, id: \.self) { font in
                Button { model.setFont(font) } label: {
                    // style: exception (Document and canvas content: each font's name shown in its own face, the font being chosen)
                    Text(font ?? AppLocalized("Default")).font(.custom(font ?? "", size: 17, relativeTo: .body))
                }
            }
        } label: {
            // A document's font name is data of any length: in the ribbon its field stops at 200 and the name is
            // cut at its tail (Task 6 fix round 1, F2). "Default" is the app's own word and always shows whole.
            field(model.format.font ?? AppLocalized("Default"), minWidth: style == .ribbon ? 120 : 150, width: style == .ribbon ? 120 : nil,
                  cap: style == .ribbon && model.format.font != nil ? Self.fontFieldMax : nil,
                  probe: style == .ribbon ? Self.identifier(.font) : nil)
        }
        // The pointer's tooltip shows a name the field cut; VoiceOver reads it once, as the value (`.help` alone
        // would also make it the hint; final review, parked 5).
        .help(model.format.font ?? "")
        .accessibilityHint(Text(verbatim: ""))
        .accessibilityLabel(AppLocalized("Font"))
        .accessibilityValue(model.format.font ?? AppLocalized("Default"))
        .accessibilityIdentifier(Self.identifier(.font))
    }

    private func sizeMenu(_ style: Style) -> some View {
        Menu {
            Button(AppLocalized("Default")) { model.setSize(nil) }
            ForEach(Self.sizes, id: \.self) { size in
                Button(String(size)) { model.setSize(size * 2) }
            }
        } label: {
            field(model.displayedPoints.map { AppLocalized("\($0) pt") } ?? AppLocalized("Size"),
                  minWidth: style == .ribbon ? 72 : 96, width: style == .ribbon ? 72 : nil,
                  probe: style == .ribbon ? Self.identifier(.size) : nil)
        }
        .accessibilityLabel(AppLocalized("Size"))
        .accessibilityValue(model.displayedPoints.map { AppLocalized("\($0) pt") } ?? AppLocalized("Default"))
        .accessibilityIdentifier(Self.identifier(.size))
    }

    private var highlightMenu: some View {
        Menu {
            ForEach(Self.highlights, id: \.name) { highlight in
                Button { model.setHighlight(highlight.value) } label: {
                    Label(highlight.name, systemImage: highlight.value == nil ? "circle.slash" : "circle.fill")
                }
                .tint(highlight.value.flatMap(OfficeChrome.highlight(named:)).map(Color.init) ?? SenkoColor.secondary)
            }
        } label: {
            swatch("highlighter", color: model.format.highlight.flatMap(OfficeChrome.highlight(named:)), label: AppLocalized("Highlight"))
        }
        .accessibilityIdentifier(Self.identifier(.highlight))
    }

    private var colorMenu: some View {
        Menu {
            ForEach(Self.colors, id: \.name) { color in
                Button { model.setColor(color.hex) } label: {
                    Label(color.name, systemImage: color.hex == nil ? "circle.slash" : "circle.fill")
                }
            }
        } label: {
            swatch("textformat", color: model.format.color.flatMap(OfficeChrome.color(hex:)), label: AppLocalized("Font Color"))
        }
        .accessibilityIdentifier(Self.identifier(.color))
    }

    /// The ribbon's font field at its widest; a longer name is cut at its tail (Task 6 fix round 1, F2; Android: 200 dp).
    static let fontFieldMax: CGFloat = 200

    /// `width`: the ribbon's minimum, growing with the text up to `cap` when given (then the text is cut at its tail).
    private func field(_ text: String, systemImage: String? = nil, minWidth: CGFloat, width: CGFloat? = nil,
                       cap: CGFloat? = nil, probe: String? = nil) -> some View {
        Self.fieldLabel(text, systemImage: systemImage, minWidth: minWidth, width: width, cap: cap, probe: probe, palette: .docs)
    }

    /// A menu field's label (Font, Size): its text and ▾ on a rounded field. Shared with Sheets, which
    /// passes its theme's `palette`.
    static func fieldLabel(_ text: String, systemImage: String? = nil, minWidth: CGFloat, width: CGFloat? = nil,
                           cap: CGFloat? = nil, probe: String? = nil, palette: OfficeFormatPalette) -> some View {
        // The ribbon's fields are `width` wide with less padding ("11 pt" in 72), and wider when their text
        // needs it ("По умолчанию"): never cut or scaled down (Task 6, the same on Android).
        HStack(spacing: width == nil ? 6 : 4) {
            if let systemImage { Image(systemName: systemImage) }
            Self.probed(probe, text) {
                if width == nil || cap != nil {
                    Text(text).lineLimit(1).truncationMode(.tail)
                } else {
                    Text(text).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                }
            }
            if width != nil { Spacer(minLength: 0) }
            if systemImage == nil { Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small) }
        }
        .foregroundStyle(palette.ink)
        .padding(.horizontal, width == nil ? 12 : 8)
        .frame(minWidth: width, maxWidth: cap, alignment: .leading)
        .frame(minWidth: width == nil ? minWidth : nil, minHeight: 44, alignment: .leading)
        .background(palette.field, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
    }

    private func swatch(_ symbol: String, color: UIColor?, label: String) -> some View {
        Self.swatchLabel(symbol, color: color, label: label, palette: .docs)
    }

    /// A colour menu's label: its symbol over the current colour. Shared with Sheets.
    static func swatchLabel(_ symbol: String, color: UIColor?, label: String, palette: OfficeFormatPalette) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).foregroundStyle(palette.ink)
            RoundedRectangle(cornerRadius: SenkoRadius.xs)
                .fill(color.map(Color.init) ?? palette.emptySwatch)
                .frame(width: 22, height: 4)
        }
        .frame(width: 56, height: 44)
        .background(palette.field, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .accessibilityLabel(label)
    }

    /// `isToggle` is false for one-shot actions (indent), which carry no on/off state.
    private func toggle(_ symbol: String, _ label: String, _ item: Item, on: Bool, isToggle: Bool = true,
                        action: @escaping () -> Void) -> some View {
        Self.toggleButton(symbol, label, id: Self.identifier(item), on: on, isToggle: isToggle, palette: .docs, action: action)
    }

    /// A 44-point format button: on (tinted) or off, or a one-shot action (`isToggle` false). Shared with
    /// Sheets; `enabled` false dims it and turns it off.
    /// `disabledOpacity`: how far a disabled button dims (Slides lifts it a little, S4 critique #20; Docs and Sheets keep 0.4).
    static func toggleButton(_ symbol: String, _ label: String, id: String, on: Bool, isToggle: Bool = true, enabled: Bool = true,
                             palette: OfficeFormatPalette, disabledOpacity: Double = SenkoOpacity.disabled, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .senkoIcon(SenkoIconSize.control, weight: .medium)
                .foregroundStyle(on ? palette.accent : palette.ink)
                .frame(width: 44, height: 44)
                .background(on ? palette.accent.opacity(SenkoOpacity.toneFill) : palette.field,
                            in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                .opacity(enabled ? 1 : disabledOpacity)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityValue(isToggle ? (on ? AppLocalized("On") : AppLocalized("Off")) : String())
        .accessibilityAddTraits(isToggle && on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    // MARK: Insert

    private func insertLabel(_ title: String, symbol: String, style: Style, id: String) -> some View {
        HStack(spacing: style == .ribbon ? 8 : 10) {
            Image(systemName: symbol)
                .senkoIcon(SenkoIconSize.control, weight: .medium)
                .foregroundStyle(SenkoColor.ember)
                .frame(width: 24)
            Self.probed(style == .ribbon ? id : nil, title) { Text(title).foregroundStyle(Color(OfficeChrome.chromeInk)).lineLimit(1) }
            if style == .sheet { Spacer(minLength: 0) }
        }
        .padding(.horizontal, style == .ribbon ? 12 : 14)
        .frame(minHeight: style == .ribbon ? 44 : 52)
        .background(Color(OfficeChrome.chromeTile), in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .contentShape(Rectangle())
    }

    private func insertButton(_ title: String, symbol: String, _ item: Item, style: Style, action: @escaping () -> Void) -> some View {
        Button(action: action) { insertLabel(title, symbol: symbol, style: style, id: Self.identifier(item)) }
            .buttonStyle(.plain)
            .accessibilityIdentifier(Self.identifier(item))
    }

    /// Rows × columns, then Insert (SPEC.md "Table editing" rule 7): 1–20 × 1–10. Slides passes its own ids and palette.
    static func tablePicker(rows: Binding<Int>, columns: Binding<Int>, idPrefix: String = "office.insert.table",
                            palette customPalette: OfficeFormatPalette? = nil, insert: @escaping () -> Void) -> some View {
        let palette = customPalette ?? .docs
        return VStack(spacing: 10) {
            Stepper(value: rows, in: OfficeTableCommands.rowRange) {
                Text("Rows: \(rows.wrappedValue)").foregroundStyle(palette.ink)
            }
            .accessibilityIdentifier(idPrefix + ".rows")
            Stepper(value: columns, in: OfficeTableCommands.columnRange) {
                Text("Columns: \(columns.wrappedValue)").foregroundStyle(palette.ink)
            }
            .accessibilityIdentifier(idPrefix + ".columns")
            tableShape(rows: rows.wrappedValue, columns: columns.wrappedValue)
            Button(action: insert) {
                Label("Insert \(rows.wrappedValue) × \(columns.wrappedValue) Table", systemImage: "tablecells")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.primary))
            .accessibilityIdentifier(idPrefix + ".insert")
        }
        .padding(SenkoSpace.s14)
        .background(palette.tile, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
    }

    /// A small preview of the grid being picked.
    private static func tableShape(rows: Int, columns: Int) -> some View {
        VStack(spacing: 2) {
            ForEach(0..<min(rows, 8), id: \.self) { _ in
                HStack(spacing: 2) {
                    ForEach(0..<columns, id: \.self) { _ in
                        Rectangle().fill(SenkoColor.ember.opacity(0.25)).frame(height: 8)
                    }
                }
            }
        }
        .frame(maxWidth: 220)
        .accessibilityHidden(true)
    }

    // MARK: Styles

    private func styleButton(_ id: String?, style: Style) -> some View {
        let name = OfficeEditorModel.galleryStyles.first { $0.id == id }?.name ?? id ?? AppLocalized("Normal")
        let current = model.format.style == id
        return Button {
            if let command = Self.command(forStyle: id) { model.perform(command) } else { model.applyStyle(id) }
        } label: {
            if style == .sheet {
                HStack {
                    styleSample(id, name: name, cap: 28)
                    Spacer()
                    if current { Image(systemName: "checkmark").foregroundStyle(SenkoColor.ember) }
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 52)
                .background(Color(OfficeChrome.chromeTile), in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            } else {
                Self.probed(Self.identifier(.style(id)), name) { styleSample(id, name: name, cap: 20) }
                    .padding(.horizontal, 12)
                    // As wide as the style's name: a long one ("Überschrift 1") is never cut (Task 6).
                    .frame(minHeight: 44, maxHeight: 44)
                    .background(current ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : Color(OfficeChrome.chromeTile), in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                    .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).stroke(current ? SenkoColor.ember : .clear, lineWidth: SenkoBorder.strong))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityIdentifier(Self.identifier(.style(id)))
    }

    /// A ribbon label recorded for the fit tests (OfficeRibbonLabelProbe); the sheet's (no id) as is.
    @ViewBuilder private static func probed<V: View>(_ id: String?, _ text: String, @ViewBuilder _ content: () -> V) -> some View {
        #if DEBUG
        if let id { OfficeRibbonLabel(id: id, text: text) { content() } } else { content() }
        #else
        content()
        #endif
    }

    /// The command a gallery style has (Heading 1–3, Normal); the others apply directly.
    static func command(forStyle id: String?) -> OfficeCommand? {
        switch id {
        case nil: .normal
        case "Heading1": .heading1
        case "Heading2": .heading2
        case "Heading3": .heading3
        default: nil
        }
    }

    /// The style's name drawn in its own look, like Word's gallery.
    private func styleSample(_ id: String?, name: String, cap: CGFloat) -> some View {
        let look = OfficeChrome.look(for: id)
        return Text(name)
            // style: exception (Document and canvas content: the style's name drawn in the style's own size and weight)
            .font(.system(size: min(look.points * 1.2, cap), weight: look.bold ? .semibold : .regular))
            .italic(look.italic)
            .foregroundStyle(Color(OfficeChrome.chromeSample(look.color)))
            .lineLimit(1)
    }

    // MARK: Table (the ribbon's Table tab; SPEC.md "Table editing" rule 6)

    private func tableButton(_ command: OfficeEditorModel.TableCommand) -> some View {
        let item = (OfficeTableCommands.inserts + OfficeTableCommands.deletes).first { $0.command == command }
        let destructive = OfficeTableCommands.deletes.contains { $0.command == command }
        return Button { model.run(command) } label: {
            HStack(spacing: 6) {
                Image(systemName: item?.symbol ?? "tablecells")
                    .foregroundStyle(destructive ? SenkoColor.error : SenkoColor.ember)
                // The cell toolbar's short title on screen; VoiceOver says the whole command.
                Self.probed(Self.identifier(.table(command)), OfficeTableCommands.short(command)) {
                    Text(OfficeTableCommands.short(command)).foregroundStyle(Color(OfficeChrome.chromeInk)).lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Color(OfficeChrome.chromeTile), in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!model.canRun(command))
        .accessibilityLabel(command.title)
        .accessibilityIdentifier(Self.identifier(.table(command)))
    }
}

/// Insert › Table on the ribbon: the rows × columns picker in a popover anchored to the button.
// style: exception (System alerts, menus and lists: a plain button around the caller's label that opens the table picker in a system popover; draws no look of its own)
struct OfficeRibbonTableButton<Label: View>: View {
    let model: OfficeEditorModel
    let label: Label
    @State private var choosing = false
    @State private var rows = 3
    @State private var columns = 3
    /// Insert was tapped: the table goes in once the popover is gone, so the responder UIKit gives
    /// back on its dismissal doesn't take the new cell's keyboard.
    @State private var inserting = false

    var body: some View {
        Button { choosing = true } label: { label }
            .buttonStyle(.plain)
            .popover(isPresented: $choosing) {
                OfficeFormatControls.tablePicker(rows: $rows, columns: $columns) {
                    inserting = true
                    choosing = false
                }
                .onDisappear {
                    guard inserting else { return }
                    inserting = false
                    DispatchQueue.main.async { model.insertTable(rows: rows, columns: columns) }
                }
                .frame(width: 300)
                .padding(12)
                .tint(SenkoColor.ember)
                .presentationCompactAdaptation(.popover)
            }
    }
}

/// The colours of the shared format controls: Docs' paper by default (`docs`); Sheets passes its
/// light or dark theme's.
@MainActor
struct OfficeFormatPalette {
    var ink: Color
    /// A control's field.
    var field: Color
    /// A larger tile (an insert button, a labelled command).
    var tile: Color
    var accent: Color
    var secondary: Color
    /// A colour swatch with no colour.
    var emptySwatch: Color

    static var docs: OfficeFormatPalette {
        OfficeFormatPalette(ink: Color(OfficeChrome.chromeInk), field: Color(OfficeChrome.chromeField), tile: Color(OfficeChrome.chromeTile), accent: SenkoColor.ember,
                            secondary: Color(OfficeChrome.chromeSecondary), emptySwatch: Color(OfficeChrome.chromeSwatch))
    }
}
