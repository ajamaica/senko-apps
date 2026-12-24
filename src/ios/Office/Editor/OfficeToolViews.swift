import SwiftUI

/// One tool of the ribbon's row or the format sheet's grid (DocsTools): its icon and name on a tile. A switch shows
/// tinted while on; a menu opens its entries (the current one ticked); a form opens its sheet.
struct OfficeToolCell: View {
    let model: OfficeEditorModel
    let tool: DocsEditorTool
    let style: OfficeFormatControls.Style

    static func identifier(_ id: String) -> String { "office.tool.\(id)" }

    var body: some View {
        Group {
            if case .menu(let entries) = tool.action {
                Menu {
                    ForEach(entries) { entry in
                        Button(role: entry.destructive ? .destructive : nil) { model.run(entry) } label: {
                            Label(entry.title, systemImage: entry.on == true ? "checkmark" : entry.symbol)
                        }
                        .disabled(!model.canRun(entry))
                        .accessibilityIdentifier(Self.identifier(entry.id))
                    }
                } label: {
                    tile(menu: true)
                }
            } else {
                Button { model.run(tool) } label: { tile(menu: false) }
                    .buttonStyle(.plain)
            }
        }
        .disabled(!model.canRun(tool))
        .accessibilityLabel(tool.title)
        .accessibilityValue(tool.on.map { $0 ? AppLocalized("On") : AppLocalized("Off") } ?? "")
        .accessibilityAddTraits(tool.on == true ? .isSelected : [])
        .accessibilityIdentifier(Self.identifier(tool.id))
    }

    private func tile(menu: Bool) -> some View {
        let on = tool.on == true
        return HStack(spacing: style == .ribbon ? 8 : 10) {
            Image(systemName: tool.symbol)
                .senkoIcon(SenkoIconSize.control, weight: .medium)
                .foregroundStyle(tool.destructive ? SenkoColor.error : SenkoColor.ember)
                .frame(width: 24)
            Text(tool.title).foregroundStyle(Color(OfficeChrome.chromeInk)).lineLimit(style == .ribbon ? 1 : 3)
            if style == .sheet { Spacer(minLength: 0) }
            if menu {
                Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small).foregroundStyle(Color(OfficeChrome.chromeSecondary))
            }
        }
        .padding(.horizontal, style == .ribbon ? 12 : 14)
        .frame(minHeight: style == .ribbon ? 44 : 52)
        .background(on ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : Color(OfficeChrome.chromeTile), in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).stroke(on ? SenkoColor.ember : .clear, lineWidth: SenkoBorder.strong))
        .contentShape(Rectangle())
    }
}

/// The format sheet's More tab (phones): the contextual tools first, then Review, Layout and View, each a titled grid.
struct OfficeToolSections: View {
    let model: OfficeEditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title = model.contextTitle { section(title, .context) }
            section(AppLocalized("Review"), .review)
            section(AppLocalized("Layout"), .layout)
            section(AppLocalized("View"), .view)
        }
        .padding(.bottom, 24)
    }

    @ViewBuilder private func section(_ title: String, _ group: DocsToolGroup) -> some View {
        let tools = model.tools(group)
        if !tools.isEmpty {
            Text(title).senkoType(.headline).foregroundStyle(SenkoColor.ink)
                .accessibilityAddTraits(.isHeader)
            OfficeToolGrid(model: model, tools: tools)
                .accessibilityIdentifier("office.tools.\(group.rawValue)")
        }
    }
}

/// Tools as the format sheet's tiles, two or more across.
struct OfficeToolGrid: View {
    let model: OfficeEditorModel
    let tools: [DocsEditorTool]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
            ForEach(tools) { OfficeToolCell(model: model, tool: $0, style: .sheet) }
        }
    }
}

/// A tool's form (a chart's title or data, a diagram's items, a form field's name and choices, a date): its fields,
/// Cancel and Done. Done keeps the sheet up, with the form's own message, when what was typed can't be used.
struct OfficeToolFormSheet: View {
    let form: DocsToolForm
    /// False when the values can't be used.
    let submit: ([String: String]) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String]
    @State private var dates: [String: Date]
    @State private var refused = false
    @FocusState private var focused: String?

    init(form: DocsToolForm, submit: @escaping ([String: String]) -> Bool) {
        self.form = form
        self.submit = submit
        _values = State(initialValue: Dictionary(uniqueKeysWithValues: form.fields.map { ($0.key, $0.value) }))
        _dates = State(initialValue: Dictionary(uniqueKeysWithValues: form.fields.filter { $0.kind == .date }.map {
            ($0.key, Self.day.date(from: $0.value) ?? Date())
        }))
    }

    /// `YYYY-MM-DD`, as WordCraft takes a date.
    static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    var body: some View {
        NavigationStack {
            Form {
                ForEach(form.fields) { field in
                    Section {
                        control(field)
                    } header: {
                        Text(field.label)
                    } footer: {
                        if let hint = field.hint { Text(hint) }
                    }
                }
                if refused, let problem = form.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(SenkoColor.error)
                        .accessibilityIdentifier("office.form.problem")
                }
            }
            .scrollContentBackground(.hidden)
            .background(SenkoColor.paper.ignoresSafeArea())
            .senkoNavigationTitle(Text(form.title))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Cancel", systemImage: "xmark") }
                        .help("Cancel").accessibilityLabel("Cancel")
                        .accessibilityIdentifier("office.form.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: done) { Label("Done", systemImage: "checkmark") }
                        .help("Done").accessibilityLabel("Done")
                        .accessibilityIdentifier("office.form.done")
                }
            }
        }
        .tint(SenkoColor.ember)
        .onAppear { focused = form.fields.first { $0.kind == .text || $0.kind == .lines }?.key }
        .accessibilityIdentifier("office.form")
    }

    @ViewBuilder private func control(_ field: DocsToolForm.Field) -> some View {
        let value = Binding(get: { values[field.key] ?? "" }, set: { values[field.key] = $0 })
        switch field.kind {
        case .text:
            TextField(field.label, text: value)
                .focused($focused, equals: field.key)
                .submitLabel(.done)
                .onSubmit(done)
                .accessibilityIdentifier("office.form.\(field.key)")
        case .lines:
            TextEditor(text: value)
                .focused($focused, equals: field.key)
                .frame(minHeight: 120)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel(field.label)
                .accessibilityIdentifier("office.form.\(field.key)")
        case .choice(let choices):
            ForEach(choices, id: \.value) { choice in
                Button { value.wrappedValue = choice.value } label: {
                    Label {
                        Text(choice.title).foregroundStyle(SenkoColor.ink)
                    } icon: {
                        Image(systemName: value.wrappedValue == choice.value ? "checkmark.circle.fill" : "circle")
                    }
                }
                .accessibilityAddTraits(value.wrappedValue == choice.value ? .isSelected : [])
                .accessibilityIdentifier("office.form.\(field.key).\(choice.value)")
            }
        case .date:
            DatePicker(field.label, selection: Binding(get: { dates[field.key] ?? Date() }, set: {
                dates[field.key] = $0
                values[field.key] = Self.day.string(from: $0)
            }), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .accessibilityIdentifier("office.form.\(field.key)")
        }
    }

    private func done() {
        var values = values
        // A date nobody moved is the day shown.
        for (key, date) in dates where (values[key] ?? "").isEmpty { values[key] = Self.day.string(from: date) }
        if submit(values) { dismiss() } else { refused = true }
    }
}
