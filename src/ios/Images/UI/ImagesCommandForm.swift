import SwiftUI

/// Parameter controls come from the pinned engine's registry, so availability and
/// command dispatch have the same source as the editor and agent tool.
struct ImagesCommandForm: View {
    @Bindable var model: ImagesEditorModel
    let command: ImagesRegisteredCommand
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String:String] = [:]
    @State private var validation: String?
    @State private var toneParameters: [String:ImagesJSON] = [:]
    @State private var targetLayer: UInt64?
    @State private var loaded = false
    @State private var adjustmentKind: String?
    @State private var draftVersion: ImagesVersion?
    @State private var showAdvanced = false
    /// Live preview on the canvas (a staged render; no history until Apply). On at first for adjustments and filters
    /// up to 12 MP (`ImagesEditorModel.previewsByDefault`).
    @State private var preview = true
    private let labels = ImagesCommandLabels.shared
    private var staleDraft: Bool { draftVersion.map { $0 != model.snapshot.version } ?? false }
    private var tone: String? {
        let kind = command.id == "layer.setAdjustment" ? adjustmentKind ?? model.snapshot.document?.active?.adjustmentKind : command.id.split(separator:".").last.map(String.init)
        return ["curves","levels"].contains(kind ?? "") ? kind : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if command.enabled {
                    Toggle(isOn: $preview) { Label("Preview", systemImage: "eye") }
                        .tint(SenkoColor.ember).frame(minHeight: 44).accessibilityIdentifier("images.panel.preview")
                }
                if let tone {
                    ImagesToneControls(kind:tone, mode:model.snapshot.document?.mode ?? "RGB", parameters:$toneParameters)
                }
                let fields = tone == nil ? ImagesParameter.fields(command.params) : []
                let controls = fields.map { ($0, ImagesParameter.control(for: $0, command: command.id, labels: labels)) }
                let plain = controls.filter { $0.1 != .advanced }, advanced = controls.filter { $0.1 == .advanced }
                if !plain.isEmpty {
                    Section {
                        ForEach(plain, id: \.0.id) { field, control in row(field, control) }
                    } footer: {
                        if plain.contains(where: { [.number, .text].contains($0.1) }) { Text("Leave a field empty to use its default.") }
                    }
                }
                if !advanced.isEmpty {
                    Section {
                        DisclosureGroup(isExpanded: $showAdvanced) {
                            ForEach(advanced, id: \.0.id) { field, control in row(field, control) }
                        } label: {
                            Label("Advanced", systemImage: "slider.horizontal.3").foregroundStyle(SenkoColor.ink)
                        }.accessibilityIdentifier("images.panel.advanced")
                    }
                }
                if let message = validation ?? model.error { Text(message).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.error) }
                if staleDraft { Text("This image changed while these settings were open. Reopen the tool to use the latest image.").foregroundStyle(SenkoColor.secondary) }
                if let reason = command.disabledReason { Text(reason).foregroundStyle(SenkoColor.secondary) }
            }.scrollContentBackground(.hidden).background(SenkoColor.paper)
                .navigationTitle(labels.titleText(for: command)).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) {
                        Button { dismiss() } label: { Label("Cancel", systemImage:"xmark").labelStyle(.iconOnly) }
                            .disabled(model.busy).frame(minWidth:44, minHeight:44).accessibilityIdentifier("images.panel.cancel")
                    }
                    ToolbarItem(placement:.confirmationAction) {
                        Button {
                            do {
                                let params = try parameters()
                                validation = nil
                                Task { await model.run(command.id, params,expected:draftVersion); if model.error == nil { dismiss() } }
                            } catch { validation = error.localizedDescription }
                        } label: { Label("Apply", systemImage:"checkmark").labelStyle(.iconOnly) }
                            .disabled(model.busy || !command.enabled || staleDraft || draftVersion == nil)
                            .frame(minWidth:44, minHeight:44).accessibilityIdentifier("images.panel.apply")
                    }
                }
        }.tint(SenkoColor.ember).interactiveDismissDisabled(model.busy)
            .task(id: previewKey) {
                // Debounced: the canvas re-renders 200 ms after the last change (a slider drag renders when it pauses).
                guard previewKey != nil else { model.cancelCommandPreview(); return }
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard let params = try? parameters() else { return }
                model.previewCommand(command.id, params)
            }
            .onDisappear { model.cancelCommandPreview() }
            .onAppear {
                guard !loaded else { return }; loaded = true
                // The canvas stays live behind the half-height form: the tool search's keyboard would cover the form.
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                preview = ImagesEditorModel.previewsByDefault(command.id, pixels: model.snapshot.width * model.snapshot.height)
                // The form is another edit: Move's open free transform and Adjust's pending values are committed first
                // (only one staged frame shows).
                if model.pending == nil, !model.adjustUnsettled { draftVersion = model.snapshot.version }
                else { Task { await model.commitPending(); await model.commitAdjust(); draftVersion = model.snapshot.version } }
                if command.id == "layer.setAdjustment", let layer = model.snapshot.document?.active {
                    targetLayer = layer.id
                    adjustmentKind = layer.adjustmentKind
                    toneParameters = layer.adjustmentParams ?? [:]
                    for (key,value) in toneParameters {
                        if case .string(let text) = value { values[key] = text }
                        else if let bytes = try? JSONEncoder().encode(value) { values[key] = String(decoding:bytes,as:UTF8.self) }
                    }
                }
            }
    }
    /// The command's parameters as the form has them now (Apply and the preview send the same).
    private func parameters() throws -> [String: ImagesJSON] {
        var params = try ImagesParameter.parameters(fields:ImagesParameter.fields(command.params), values:values)
        if tone != nil { params.merge(toneParameters) { _, value in value } }
        if let targetLayer { params["layer"] = .number(Double(targetLayer)) }
        return params
    }
    /// What the preview shows, as a key that changes with every setting: nil while Preview is off, the form is not
    /// ready, the command can't run, or the image changed under it.
    private var previewKey: String? {
        guard preview, command.enabled, draftVersion != nil, !staleDraft, let params = try? parameters() else { return nil }
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(params)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    /// A curated label is looked up in the string catalog; a generated one is shown as the engine spells it.
    private func labelText(_ field: ImagesParameter) -> Text {
        let text = labels.label(command: command.id, param: field.id)
        return labels.hasLabel(command: command.id, param: field.id) ? Text(LocalizedStringKey(ImagesCommandLabels.catalogKey(text))) : Text(verbatim: text)
    }

    @ViewBuilder private func row(_ field: ImagesParameter, _ control: ImagesParameterControl) -> some View {
        switch control {
        case .slider(let range, let step, let unit):
            // Seeded at the engine default; a value is only sent once the slider moves.
            SenkoSliderRow(LocalizedStringKey(ImagesCommandLabels.catalogKey(labels.label(command: command.id, param: field.id))),
                           value: Binding(get: { ImagesParameter.sliderStart(stored: values[field.id], field: field, range: range) },
                                          set: { values[field.id] = ImagesParameter.sliderText($0) }),
                           in: range, step: step, format: { ImagesParameter.sliderValueText($0, unit: unit) })
                .withTextRole(.body)
                .accessibilityIdentifier("images.panel.param.\(field.id)")
        case .toggle:
            Toggle(isOn: Binding(get: { values[field.id].map { $0 == "true" } ?? field.defaultBool },
                                 set: { values[field.id] = $0 ? "true" : "false" })) { labelText(field) }
                .tint(SenkoColor.ember).frame(minHeight: 44).accessibilityIdentifier("images.panel.param.\(field.id)")
        case .choice(let options):
            Picker(selection: binding(field.id)) {
                Text("Default").tag("")
                ForEach(options, id: \.self) { Text(verbatim: $0).tag($0) }
            } label: { Label { labelText(field) } icon: { Image(systemName: "list.bullet") } }
        case .advanced:
            VStack(alignment: .leading, spacing: 6) {
                labelText(field)
                TextField(labels.label(command: command.id, param: field.id), text: binding(field.id), prompt: Text(field.placeholder), axis: .vertical)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().senkoType(.headline, plain: true).monospaced()
            }.padding(.vertical, 4)
        case .number, .text:
            // The name leading and the value trailing, as Settings does; an empty value keeps the default.
            LabeledContent {
                HStack(spacing: 4) {
                    TextField(labels.label(command: command.id, param: field.id), text: binding(field.id), prompt: Text(field.placeholder))
                        .keyboardType(field.numeric ? .numbersAndPunctuation : .default)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .multilineTextAlignment(.trailing).monospacedDigit()
                    if let unit = field.unit ?? labels.unit(command: command.id, param: field.id) { Text(unit).foregroundStyle(SenkoColor.secondary) }
                }
            } label: { labelText(field) }
        }
    }

    private func binding(_ key: String) -> Binding<String> { Binding(get:{ values[key] ?? "" }, set:{ values[key] = $0 }) }
}

struct ImagesParameter: Identifiable {
    let id: String
    let descriptor: String
    var label: String { Self.generatedLabel(id) }
    var boolean: Bool { descriptor.hasPrefix("bool") }
    var numeric: Bool { descriptor.hasPrefix("px") || descriptor.hasPrefix("pt") || descriptor.hasPrefix("deg") || descriptor.hasPrefix("id") || descriptor.hasPrefix("int") || descriptor.hasPrefix("number") || descriptor.first?.isNumber == true || descriptor.hasPrefix("-") }
    var structured: Bool { descriptor.hasPrefix("json") || descriptor.hasPrefix("object") || descriptor.hasPrefix("{") || descriptor.hasPrefix("[") }
    var options: [String] {
        guard descriptor.first == "\"", let end = descriptor.dropFirst().firstIndex(of:"\"") else { return [] }
        let values = descriptor[descriptor.index(after:descriptor.startIndex)..<end].split(separator:"|").map(String.init)
        return values.count > 1 && !values.contains(where:{ $0.contains("…") }) ? values : []
    }
    var placeholder: String { numeric ? "Default" : descriptor.hasPrefix("[") ? "Values separated by commas, or an array" : structured ? "Array or object" : "Default" }
    /// The unit the engine measures this value in, shown beside the field.
    var unit: String? {
        if descriptor.hasPrefix("px") { return "px" }
        if descriptor.hasPrefix("pt") { return "pt" }
        if descriptor.hasPrefix("deg") { return "°" }
        if descriptor.hasPrefix("%") || descriptor.hasPrefix("percent") { return "%" }
        return nil
    }
    static func fields(_ spec: String) -> [Self] {
        let chars = Array(spec)
        var depth = 0, index = 0, fields: [Self] = []
        while index < chars.count {
            let char = chars[index]
            if char == "{" { depth += 1 }
            if char == "}" { depth -= 1 }
            if char == "\"" {
                var end = index + 1
                while end < chars.count && chars[end] != "\"" { if chars[end] == "\\" { end += 1 }; end += 1 }
                if depth == 1 && end + 1 < chars.count && chars[end+1] == ":" {
                    let key = String(chars[(index+1)..<end])
                    var stop = end + 2, nested = 0, quoted = false
                    while stop < chars.count {
                        let c = chars[stop]
                        if c == "\"" { quoted.toggle() }
                        if !quoted {
                            if c == "[" || c == "{" { nested += 1 }
                            if c == "]" || c == "}" { if nested == 0 { break }; nested -= 1 }
                            if c == "," && nested == 0 { break }
                        }
                        stop += 1
                    }
                    fields.append(.init(id:key, descriptor:String(chars[(end+2)..<stop]).trimmingCharacters(in:.whitespaces)))
                    index = stop - 1
                } else { index = end }
            }
            index += 1
        }
        return fields
    }
    static func parameters(fields: [Self], values: [String:String]) throws -> [String:ImagesJSON] {
        var result: [String:ImagesJSON] = [:]
        for field in fields {
            guard let value = values[field.id]?.trimmingCharacters(in:.whitespacesAndNewlines), !value.isEmpty else { continue }
            if field.boolean {
                guard ["true","false"].contains(value) else { throw Validation(message:"Choose On or Off for \(field.label).") }
                result[field.id] = .bool(value == "true")
            }
            else if field.numeric {
                guard let number = Double(value), number.isFinite else { throw Validation(message:"Enter a number for \(field.label).") }
                result[field.id] = .number(number)
            } else if field.structured {
                if field.descriptor.hasPrefix("["), !value.hasPrefix("[") {
                    result[field.id] = .array(try value.split(separator:",",omittingEmptySubsequences:false).map {
                    guard let number = Double($0.trimmingCharacters(in:.whitespaces)), number.isFinite else { throw Validation(message:"Use comma-separated numbers for \(field.label).") }
                    return .number(number)
                    })
                } else {
                    guard let parsed = try? JSONDecoder().decode(ImagesJSON.self,from:Data(value.utf8)) else { throw Validation(message:"Check the array or object for \(field.label).") }
                    if field.descriptor.hasPrefix("[") {
                        guard case .array = parsed else { throw Validation(message:"Enter an array for \(field.label).") }
                    } else if field.descriptor.hasPrefix("{") || field.descriptor.hasPrefix("object") {
                        guard case .object = parsed else { throw Validation(message:"Enter an object for \(field.label).") }
                    }
                    result[field.id] = parsed
                }
            } else { result[field.id] = .string(value) }
        }
        return result
    }
    private struct Validation: LocalizedError { let message: String; var errorDescription: String? { message } }
}
