import SwiftUI
import CoreText

/// A catalog control's typed form; users edit native fields, never command strings or JSON (More Tools, ribbon forms, the text editor).
struct DeckControlForm: View {
    @Bindable var model: DeckModel
    let control: DeckValue
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: DeckValue] = [:]
    @State private var revision: Double?
    @State private var ready = false
    @State private var currentValuesKnown = false
    @State private var originalValues: [String: DeckValue] = [:]
    @State private var validation: String?
    @State private var gradientPresets: [DeckValue] = []
    @FocusState private var keyboard: Bool
    private var fields: [DeckValue] { control["fields"].array }
    private var stale: Bool { revision != model.state["revision"].number }
    var body: some View {
        NavigationStack {
            Form {
                ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                    if ["choice", "bool"].contains(field["type"].text) { Section { editor(field) }.listRowBackground(SenkoColor.raised) } else { Section(SlideCatalogNames.word(field["label"].text)) { editor(field) }.listRowBackground(SenkoColor.raised) }
                }
                if let error = validation ?? model.error { Text(SlidesMessages.shown(error)).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.error).listRowBackground(SenkoColor.raised) }
                if stale { Text("These slides changed. Reopen this tool to use the latest selection.").foregroundStyle(SenkoColor.secondary).listRowBackground(SenkoColor.raised) }
            }.scrollDismissesKeyboard(.interactively).scrollContentBackground(.hidden).background(SenkoColor.surface)
                .accessibilityIdentifier("slides.form")
                .navigationTitle(SlideCatalogNames.command(control)).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(model.busy).accessibilityIdentifier("slides.form.cancel") }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Apply") {
                            do {
                                if currentValuesKnown && fields.allSatisfy({values[$0["key"].text] == originalValues[$0["key"].text]}) {dismiss();return}
                                let params = try parameters()
                                keyboard = false
                                Task { await model.command(control["id"].text, params, expected: revision); if model.error == nil { dismiss() } }
                            } catch { validation = error.localizedDescription }
                        }.disabled(model.busy || stale || !ready || revision == nil || !model.enabled(control["id"].text))
                        .accessibilityIdentifier("slides.form.apply")
                    }
                    ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { keyboard = false }.frame(minHeight: 48) }
                }
        }.tint(SenkoColor.ember).interactiveDismissDisabled(model.busy)
        .onChange(of: values["class"]) { _, _ in
            if let field=fields.first(where: { $0["gallery"].text == "animations" }), !options(field).contains(where: { $0.value == values["effect"] }) { values["effect"] = options(field).first?.value }
        }.onAppear {
            guard revision == nil else { return }
            revision = model.state["revision"].number
            for field in fields {
                let key = field["key"].text
                let selectedShape = model.state["slide"]["shapes"].array.first { model.selected.contains($0["id"]) }
                if key == "categories", let chart = selectedShape?["chart"], chart != .null { values[key] = .string(chart["categories"].array.map(\.text).joined(separator: "\n")) }
                else if field["default"] != .null { values[key] = field["default"] }
                else if field["type"].text == "choice" { values[key] = options(field).first?.value }
                else if field["type"].text == "gradient" {
                    values[key] = .object(["angle": .number(0), "kind": .string("linear"), "stops": .array([.array([.number(0), .string("#FFFFFF")]), .array([.number(1), .string("#C26742")])])])
                } else if field["type"].text == "series" {
                    let shape = model.state["slide"]["shapes"].array.first { model.selected.contains($0["id"]) }
                    values[key] = shape?["chart"]["series"] ?? .array([.object(["name": .string("Series 1"), "values": .array([.number(10), .number(20), .number(30)])])])
                } else if field["type"].text == "points" { values[key] = .array([.array([.number(72), .number(72)]), .array([.number(300), .number(200)])]) }
            }
        }.task {
            do {
                let current = try await model.worker.query("ui.formValues", ["id": control["id"]], projectID:model.snapshot?.projectID)
                for field in fields where current[field["key"].text] != .null { values[field["key"].text] = current[field["key"].text] }
                if current["kind"] != .null { values["kind"] = current["kind"] }
                if current["effect"] != .null { values["effect"] = current["effect"] }
                if fields.contains(where: {$0["type"].text=="gradient"}) {gradientPresets=try await model.worker.query("ui.gradientPresets", ["id":control["id"]],projectID:model.snapshot?.projectID).array}
                currentValuesKnown = !fields.isEmpty && fields.allSatisfy {current[$0["key"].text] != .null}
                originalValues = values
                ready = true
            } catch { validation = error.localizedDescription }
        }
    }
    @ViewBuilder private func editor(_ field: DeckValue) -> some View {
        let key = field["key"].text
        let kind = field["type"].text
        if kind == "choice" || (key == "option" && !options(field).isEmpty) {
            Picker(SlideCatalogNames.word(field["label"].text), selection: binding(key)) {
                if field["optional"].flag { Text("Default").tag(DeckValue.null) }
                ForEach(options(field), id: \.value) { option in Text(option.label).tag(option.value) }
            }.pickerStyle(.menu).frame(minHeight: 48)
        } else if kind == "bool" {
            Picker(SlideCatalogNames.word(field["label"].text), selection: binding(key)) {
                if field["optional"].flag { Text("Default").tag(DeckValue.null) }
                Text("On").tag(DeckValue.bool(true)); Text("Off").tag(DeckValue.bool(false))
            }.frame(minHeight: 48)
        } else if kind == "pair" || kind == "rect" {
            let labels = field["components"].array.map(\.text)
            ForEach(labels.indices, id: \.self) { index in
                HStack { Text(labels[index]).frame(minWidth: 88, alignment: .leading); TextField(labels[index], text: component(key, index)).keyboardType(.numbersAndPunctuation).focused($keyboard).multilineTextAlignment(.trailing).accessibilityLabel(labels[index]) }.frame(minHeight: 48)
            }
        } else if kind == "slides" {
            ForEach(Array(model.state["document"]["slides"].array.enumerated()),id:\.offset) {index,slide in
                Toggle("\(index+1). \(slide["title"].text)",isOn:Binding(get:{values[key]?.array.contains(.number(Double(index))) ?? false},set:{selected in var indices=values[key]?.array ?? [];let value=DeckValue.number(Double(index));indices.removeAll {$0==value};if selected {indices.append(value)};values[key] = .array(indices)})).frame(minHeight:48)
            }
        } else if kind == "gradient" {
            gradient(key)
        } else if kind == "series" {
            series(key)
        } else if kind == "points" {
            points(key)
        } else if kind == "color" {
            SlidesColorField(value: binding(key), label: SlideCatalogNames.word(field["label"].text), color: colorBinding(key), keyboard: $keyboard)
        } else if kind == "number" {
            TextField(field["optional"].flag ? AppLocalized("Default") : AppLocalized("Number"), text: string(key)).keyboardType(.numbersAndPunctuation).keepsLeftToRight().focused($keyboard).frame(minHeight: 48)
        } else {
            TextField(kind == "color" ? AppLocalized("#RRGGBB or theme color") : field["optional"].flag ? AppLocalized("Default") : SlideCatalogNames.word(field["label"].text), text: string(key), axis: .vertical)
                .textInputAutocapitalization(kind == "color" ? .never : .sentences).autocorrectionDisabled(kind == "color").focused($keyboard).frame(minHeight: 48)
        }
    }
    private struct Option { let label: String; let value: DeckValue }
    private func options(_ field: DeckValue) -> [Option] {
        let gallery = field["gallery"].text
        if field["key"] == .string("option") {
            let animation = control["id"].text.hasPrefix("animation.")
            let entries = model.snapshot?.catalog["galleries"][animation ? "animations" : "transitions"].array ?? []
            let effect = values[animation ? "effect" : "kind"]?.text ?? ""
            if let entry = entries.first(where: { $0["id"].text == effect }) { return entry["options"].array.map { Option(label: label($0.text), value: $0) } }
        }
        if gallery.isEmpty { return field["options"].array.map { Option(label: label($0.text), value: $0) } }
        var entries = gallery == "fonts" ? Array(Set((model.snapshot?.catalog["galleries"][gallery].array ?? []).map(\.text) + (CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []))).sorted().map(DeckValue.string) : model.snapshot?.catalog["galleries"][gallery].array ?? []
        if gallery == "animations" {
            let kind=values["class"]?.text ?? "entrance"
            let xml=["entrance":"entr","emphasis":"emph","exit":"exit","motionPath":"path","media":"mediacall"][kind] ?? "entr"
            entries=entries.filter { $0["class"].text == xml }
        }
        // The engine's gallery names are in the catalog-name table; layouts, objects, themes and fonts are the deck's own
        // names (document content) and stay as they are.
        // A transition name tries its context key first ("Cut (transition)" is not the clipboard's Cut).
        let named = ["shapes", "transitions", "animations", "tableStyles"].contains(gallery)
        func name(_ english: String) -> String {
            !named ? english : gallery == "transitions" ? SlideCatalogNames.word(english, context: "transition") : SlideCatalogNames.word(english)
        }
        return entries.map { item in
            if case .string = item { return Option(label: name(item.text), value: item) }
            let key = ["transitions", "animations", "layouts", "objects"].contains(gallery) ? "id" : "name"
            let base = item["label"].text.isEmpty ? item["name"].text : item["label"].text
            return Option(label: name(base), value: item[key])
        }
    }
    private func label(_ value: String) -> String { SlideCatalogNames.option(value) }
    private func colorBinding(_ key: String) -> Binding<Color> {
        Binding(get: {
            let code = values[key]?.text ?? "#C26742"
            let hex = code.hasPrefix("#") ? String(code.dropFirst()) : "C26742"
            guard let n = UInt64(hex, radix: 16), [6,8].contains(hex.count) else { return SenkoColor.ember }
            let rgb = hex.count == 8 ? n >> 8 : n
            // style: exception (Document and canvas content: the colour value the field holds)
            return Color(red: Double((rgb >> 16) & 255)/255, green: Double((rgb >> 8) & 255)/255, blue: Double(rgb & 255)/255, opacity: hex.count == 8 ? Double(n & 255)/255 : 1)
        }, set: { color in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
            guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
            values[key] = .string(String(format: "#%02X%02X%02X%02X", Int((r*255).rounded()), Int((g*255).rounded()), Int((b*255).rounded()), Int((a*255).rounded())))
        })
    }
    private func binding(_ key: String) -> Binding<DeckValue> { Binding(get: { values[key] ?? .null }, set: { values[key] = $0 }) }
    private func display(_ value: DeckValue) -> String {
        switch value { case .string(let s): return s; case .number(let n): return n.rounded() == n ? String(format: "%.0f", n) : n.description; default: return "" }
    }
    private func string(_ key: String) -> Binding<String> { Binding(get: { display(values[key] ?? .null) }, set: { values[key] = .string($0) }) }
    private func component(_ key: String, _ index: Int) -> Binding<String> {
        Binding(get: { let a = values[key]?.array ?? []; return a.indices.contains(index) ? display(a[index]) : "" }, set: { next in
            var a = values[key]?.array ?? []; while a.count <= index { a.append(.null) }; a[index] = .string(next); values[key] = .array(a)
        })
    }
    @ViewBuilder private func gradient(_ key: String) -> some View {
        ScrollView(.horizontal,showsIndicators:false) {HStack {ForEach(gradientPresets,id:\.self) {preset in
            Button(preset["label"].text) {Task {if case .object(let params)=preset["params"] {await model.command(control["id"].text,params,expected:revision);if model.error==nil {dismiss()}}}}.frame(minHeight:48).disabled(model.busy || stale)
        }}}

        let value = values[key] ?? .null
        TextField("Angle (degrees)", text: nested(key, "angle")).keyboardType(.numbersAndPunctuation).keepsLeftToRight().focused($keyboard).frame(minHeight: 48)
        Picker("Gradient", selection: nested(key, "kind")) { Text("Linear (gradient)").tag("linear"); Text("Radial").tag("radial"); Text("Rectangular").tag("rectangular"); Text("Shape").tag("shape") }.frame(minHeight: 48)
        Toggle("Rotate with shape", isOn: Binding(get: { values[key]?["rotateWithShape"] == .null ? true : values[key]?["rotateWithShape"].flag ?? true }, set: { next in var object: [String:DeckValue] = [:]; if case .object(let existing) = values[key] { object = existing }; object["rotateWithShape"] = .bool(next); values[key] = .object(object) })).frame(minHeight:48)
        if value["kind"].text != "linear" {
            ForEach(0..<4, id: \.self) { index in
                HStack { Text([AppLocalized("Focus left"), AppLocalized("Focus top"), AppLocalized("Focus right"), AppLocalized("Focus bottom")][index]); TextField("0–1", text: gradientFocus(key,index)).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing) }.frame(minHeight:48)
            }
        }
        let stops = value["stops"].array
        ForEach(stops.indices, id: \.self) { index in
            HStack {
                TextField("Position 0–1", text: nestedCell(key, "stops", index, 0)).accessibilityLabel("Gradient stop \(index + 1) position").keyboardType(.numbersAndPunctuation).keepsLeftToRight().focused($keyboard)
                TextField("Color", text: nestedCell(key, "stops", index, 1)).accessibilityLabel("Gradient stop \(index + 1) color").textInputAutocapitalization(.never).focused($keyboard)
                if stops.count > 2 { Button("Remove") { changeStops(key) { $0.remove(at: index) } }.accessibilityLabel("Remove gradient stop \(index + 1)") }
            }.frame(minHeight: 48)
        }
        Button("Add color stop") { changeStops(key) { $0.append(.array([.number(0.5), .string("#C26742")])) } }.frame(minHeight: 48)
    }
    private func nested(_ key: String, _ child: String) -> Binding<String> { Binding(get: { display(values[key]?[child] ?? .null) }, set: { next in
        var o: [String: DeckValue] = [:]; if case .object(let existing) = values[key] { o = existing }; o[child] = .string(next); values[key] = .object(o)
    }) }
    private func gradientFocus(_ key: String, _ index: Int) -> Binding<String> {
        Binding(get: {
            let focus = values[key]?["focus"].array ?? []
            return focus.count > index ? display(focus[index]) : "0.5"
        }, set: { next in
            var object: [String: DeckValue] = [:]
            if case .object(let existing) = values[key] { object = existing }
            var focus = object["focus"]?.array ?? Array(repeating: .number(0.5), count: 4)
            focus[index] = .string(next)
            object["focus"] = .array(focus)
            values[key] = .object(object)
        })
    }
    private func changeStops(_ key: String, _ change: (inout [DeckValue]) -> Void) {
        var o: [String: DeckValue] = [:]; if case .object(let existing) = values[key] { o = existing }; var a = o["stops"]?.array ?? []; change(&a); o["stops"] = .array(a); values[key] = .object(o)
    }
    private func nestedCell(_ key: String, _ child: String, _ row: Int, _ col: Int) -> Binding<String> { Binding(get: {
        let rows = values[key]?[child].array ?? []; guard rows.indices.contains(row), rows[row].array.indices.contains(col) else { return "" }; return display(rows[row].array[col])
    }, set: { next in changeStops(key) { rows in var a = rows[row].array; a[col] = .string(next); rows[row] = .array(a) } }) }
    @ViewBuilder private func points(_ key: String) -> some View {
        let rows = values[key]?.array ?? []
        ForEach(rows.indices, id: \.self) { index in
            HStack { TextField("X", text: point(key, index, 0)); TextField("Y", text: point(key, index, 1)); if rows.count > 2 { Button("Remove") { var a = rows; a.remove(at: index); values[key] = .array(a) } } }
                .keyboardType(.numbersAndPunctuation).keepsLeftToRight().focused($keyboard).frame(minHeight: 48)
        }
        Button("Add point") { values[key] = .array(rows + [.array([.number(0), .number(0)])]) }.frame(minHeight: 48)
    }
    private func point(_ key: String, _ row: Int, _ col: Int) -> Binding<String> { Binding(get: { display(values[key]?.array[row].array[col] ?? .null) }, set: { next in
        var a = values[key]?.array ?? []; var p = a[row].array; p[col] = .string(next); a[row] = .array(p); values[key] = .array(a)
    }) }
    @ViewBuilder private func series(_ key: String) -> some View {
        let rows = values[key]?.array ?? []
        ForEach(rows.indices, id: \.self) { index in
            VStack(alignment: .leading) {
                TextField("Series name", text: seriesName(key, index)).focused($keyboard).frame(minHeight: 48)
                TextField("Values, one per line", text: seriesValues(key, index), axis: .vertical).keyboardType(.numbersAndPunctuation).keepsLeftToRight().focused($keyboard).frame(minHeight: 48)
                Button("Remove series", role: .destructive) { var a = rows; a.remove(at: index); values[key] = .array(a) }.frame(minHeight: 48)
            }
        }
        Button("Add series") { values[key] = .array(rows + [.object(["name": .string("Series \(rows.count + 1)"), "values": .string("")])]) }.frame(minHeight: 48) // l10n-ok: "Series N" is the new series' name in the document
    }
    private func seriesName(_ key: String, _ index: Int) -> Binding<String> { Binding(get: { values[key]?.array[index]["name"].text ?? "" }, set: { next in
        var a = values[key]?.array ?? []; a[index] = .object(["name": .string(next), "values": a[index]["values"]]); values[key] = .array(a)
    }) }
    private func seriesValues(_ key: String, _ index: Int) -> Binding<String> { Binding(get: {
        let v = values[key]?.array[index]["values"] ?? .null; if case .string = v { return v.text }; return v.array.map(display).joined(separator: "\n")
    }, set: { next in var a = values[key]?.array ?? []; a[index] = .object(["name": a[index]["name"], "values": .string(next)]); values[key] = .array(a) }) }
    private func number(_ value: DeckValue, _ label: String) throws -> DeckValue {
        if case .number = value { return value }
        guard let n = Double(value.text.trimmingCharacters(in: .whitespacesAndNewlines)), n.isFinite else { throw DeckSession.Failure(message: AppLocalized("Enter a number: \(label)")) }
        return .number(n)
    }
    private func numericList(_ value: DeckValue, _ label: String) throws -> DeckValue {
        if case .array = value { return .array(try value.array.map { try number($0, label) }) }
        return .array(try value.text.components(separatedBy: CharacterSet(charactersIn: ",\n")).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { try number(.string($0), label) })
    }
    private func parameters() throws -> [String: DeckValue] {
        var output: [String: DeckValue] = [:]; if case .object(let p) = control["params"] { output = p }
        if ["shape.effects", "shape.fill", "design.background"].contains(control["id"].text) { output["_nativeForm"] = .bool(true) }
        for field in fields {
            let key = field["key"].text, label = SlideCatalogNames.word(field["label"].text), type = field["type"].text
            var value = values[key] ?? .null
            if ["shape.line", "shape.effects", "picture.crop", "picture.adjust", "table.options", "chart.options", "transition.timing", "animation.timing", "animation.options", "format.paragraph", "format.margins", "show.setup", "file.properties", "media.options"].contains(control["id"].text), !key.contains("."), value == originalValues[key] { continue }
            if value == .null || value == .string("") {
                if field["optional"].flag { continue }
                if ["text", "lines", "numbers"].contains(type) { value = .string("") } else { throw DeckSession.Failure(message: AppLocalized("Required field: \(label)")) }
            }
            switch type {
            case "number": value = try number(value, label)
            case "pair", "rect": value = try numericList(value, label)
            case "numbers", "slides": value = try numericList(value, label)
            case "lines": value = .array(value.text.components(separatedBy: .newlines).filter { !$0.isEmpty }.map(DeckValue.string))
            case "points": value = .array(try value.array.map { try numericList($0, label) })
            case "series": value = .array(try value.array.map { .object(["name": $0["name"], "values": try numericList($0["values"], label)]) })
            case "gradient": let originalGradient = value; value = .object(["angle": try number(value["angle"], AppLocalized("Angle")), "kind": value["kind"], "stops": .array(try value["stops"].array.map { row in
                guard row.array.count == 2 else { throw DeckSession.Failure(message: AppLocalized("Complete each color stop.")) }
                try validateColor(row.array[1]); return .array([try number(row.array[0], AppLocalized("Stop position")), row.array[1]])
            })])
                var gradient:[String:DeckValue]=[:];if case .object(let existing)=value {gradient=existing};if originalGradient["focus"] != .null {gradient["focus"]=try numericList(originalGradient["focus"], AppLocalized("Gradient focus"))};gradient["rotateWithShape"]=originalGradient["rotateWithShape"] == .null ? .bool(true) : originalGradient["rotateWithShape"];value = .object(gradient)
            case "color": try validateColor(value)
            default: break
            }
            let path = key.split(separator: ".").map(String.init)
            if path.count == 2 { var o: [String: DeckValue] = [:]; if case .object(let p) = output[path[0]] { o = p }; o[path[1]] = value; output[path[0]] = .object(o) }
            else { output[key] = value }
        }
        return output
    }
    private func validateColor(_ value: DeckValue) throws {
        guard value.text.range(of: "^(#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?|accent[1-6]|tx[12]|bg[12]|dk[12]|lt[12]|hlink|folHlink)$", options: .regularExpression) != nil else { throw DeckSession.Failure(message: AppLocalized("Use a hex color such as #C26742 or a theme color such as accent1.")) }
    }
}

/// A form's colour (spec §4.4): Office swatches and the theme accents first, then Custom… (the system picker and
/// the colour code) — no raw hex up front.
struct SlidesColorField: View {
    @Binding var value: DeckValue
    let label: String
    @Binding var color: Color
    var keyboard: FocusState<Bool>.Binding
    @State private var custom = false

    /// The fill swatches with a colour (No Fill is a catalog entry of its own).
    private static let swatches = SlideSwatches.choices(.fill).filter { $0.hex != nil }

    /// Whether `value` picks the `RRGGBB` swatch: a whole `#RRGGBB` or `#RRGGBBAA` code, case-insensitively (so a
    /// Custom… alpha or a lower-case code ticks it too); a partial or malformed code, or a fully transparent one
    /// (alpha 00), picks none. Android twin: SlidesColorChoice.selects.
    static func selects(_ value: DeckValue, hex: String) -> Bool {
        let text = value.text
        let digits = text.dropFirst()
        guard text.hasPrefix("#"), digits.count == 6 || digits.count == 8,
              digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return false }
        if digits.count == 8 && digits.hasSuffix("00") { return false }
        return digits.prefix(6).uppercased() == hex.uppercased()
    }

    /// Whether `value` is theme accent `n` (case-insensitive).
    static func selects(_ value: DeckValue, accent n: Int) -> Bool { value.text.lowercased() == "accent\(n)" }

    var body: some View {
        OfficeFlowLayout(spacing: 8) {
            ForEach(Self.swatches, id: \.name) { choice in
                let hex = choice.hex ?? ""
                circle(id: hex, fill: Color(uiColor: sheetsColor(hex) ?? .clear), selected: Self.selects(value, hex: hex)) { value = .string("#" + hex) }
                    .accessibilityLabel(AppLocalized(String.LocalizationValue(choice.name)))
            }
            ForEach(1...6, id: \.self) { n in
                let selected = Self.selects(value, accent: n)
                SenkoChip(value: AppLocalized("Accent \(n)"), isSelected: selected) { value = .string("accent\(n)") }.emberSelected()
                    .accessibilityIdentifier("slides.form.color.accent\(n)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slides.form.color.swatches")
        DisclosureGroup(isExpanded: $custom) {
            ColorPicker(AppLocalized("Choose color"), selection: $color, supportsOpacity: true).frame(minHeight: 44)
            TextField(AppLocalized("Color code"), text: Binding(get: { value.text }, set: { value = .string($0) }))
                .textInputAutocapitalization(.never).autocorrectionDisabled().focused(keyboard)
                .accessibilityLabel(label + " " + AppLocalized("Color code"))
                .accessibilityIdentifier("slides.form.color.code")
                .frame(minHeight: 44)
        } label: {
            Text(AppLocalized("Custom…")).frame(minHeight: 44)
        }
        .accessibilityIdentifier("slides.form.color.custom")
    }

    private func circle(id: String, fill: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle().fill(fill)
                Circle().stroke(SenkoColor.line, lineWidth: SenkoBorder.regular)
                if selected { Circle().stroke(SenkoColor.ember, lineWidth: SenkoBorder.strong).padding(-SenkoSpace.s4) }
            }
            .frame(width: 32, height: 32)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("slides.form.color." + id)
    }
}
