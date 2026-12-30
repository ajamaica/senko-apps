import Foundation
import Observation

/// One command's settings while they are open (Effects, More, a layer's own adjustment): what is typed, and its live
/// preview on the canvas. The editor model holds them (`commandSettings`) from the moment the command opens until it
/// closes, not a view: a fold or a rotation moves the form between the panel and the inspector, and the inspector's
/// History tab hides it, without losing a value or the preview.
@MainActor @Observable
final class ImagesCommandSettings {
    let command: ImagesRegisteredCommand
    /// The parameters as text, by name. One that isn't here keeps the engine's default.
    var values: [String: String] = [:] { didSet { if values != oldValue { valuesChanged() } } }
    /// Curves' and Levels' parameters, and the channel and curve point being edited.
    var toneParameters: [String: ImagesJSON] = [:] { didSet { if toneParameters != oldValue { valuesChanged() } } }
    /// They hold a value they didn't open with, which closing them would lose. Written only when it turns, so a keystroke or
    /// a slider's drag redraws nothing that reads it.
    private(set) var changed = false
    /// What they opened with: nothing, or the layer's own adjustment.
    @ObservationIgnored private var openedValues: [String: String] = [:]
    @ObservationIgnored private var openedTone: [String: ImagesJSON] = [:]
    var toneChannel = ""
    var tonePoint = 0
    /// The live preview on the canvas (a staged render; no history until Apply). On at first for adjustments and filters
    /// up to 12 MP (`ImagesEditorModel.previewsByDefault`).
    var preview: Bool { didSet { if preview != oldValue { updatePreview() } } }
    var showsAdvanced = false
    /// One of the form's fields has the keyboard.
    var typing = false
    /// Why Apply couldn't read the settings.
    private(set) var validation: String?
    /// Apply is running the command: Cancel waits for it.
    private(set) var applying = false
    /// How many times Apply was refused, so the form brings its message into view each time.
    private(set) var refusals = 0
    /// The image the settings are for; nil until what was pending when they opened has landed.
    private(set) var version: ImagesVersion?
    /// `layer.setAdjustment`: the layer it edits and that layer's kind of adjustment.
    let targetLayer: UInt64?
    let adjustmentKind: String?
    @ObservationIgnored private weak var editor: ImagesEditorModel?
    @ObservationIgnored private var previewTask: Task<Void, Never>?

    init(_ command: ImagesRegisteredCommand, editor: ImagesEditorModel) {
        self.command = command
        self.editor = editor
        preview = ImagesEditorModel.previewsByDefault(command.id, pixels: editor.snapshot.width * editor.snapshot.height)
        let layer = command.id == "layer.setAdjustment" ? editor.snapshot.document?.active : nil
        targetLayer = layer?.id
        adjustmentKind = layer?.adjustmentKind
        guard let saved = layer?.adjustmentParams else { return }
        toneParameters = saved
        values = saved.compactMapValues { value in
            if case .string(let text) = value { return text }
            return (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) }
        }
        (openedValues, openedTone) = (Self.filled(values), toneParameters)
        changed = false
    }

    /// "curves" or "levels" when the command has those controls instead of a row per parameter.
    var tone: String? {
        let kind = command.id == "layer.setAdjustment" ? adjustmentKind : command.id.split(separator: ".").last.map(String.init)
        return ["curves", "levels"].contains(kind ?? "") ? kind : nil
    }
    /// The image changed under the open settings (not by their own Apply): they can't be applied any more.
    var isStale: Bool {
        guard !applying, let version, let editor else { return false }
        return version != editor.snapshot.version
    }
    var canApply: Bool { editor?.busy == false && command.enabled && version != nil && !isStale }

    /// The command's parameters as the form has them now (Apply and the preview send the same).
    func parameters() throws -> [String: ImagesJSON] {
        var params = try ImagesParameter.parameters(fields: ImagesParameter.fields(command.params), values: values)
        if tone != nil { params.merge(toneParameters) { _, value in value } }
        if let targetLayer { params["layer"] = .number(Double(targetLayer)) }
        return params
    }

    // MARK: The editor model's part (openCommand, applyCommand, closeCommand)

    /// The image is ready: the settings are for `version`, and the preview starts.
    func opened(on version: ImagesVersion) {
        self.version = version
        updatePreview()
    }

    /// Runs the command. True when it ran without an error; otherwise the form says what is wrong.
    func apply() async -> Bool {
        guard canApply, let editor else { return false }
        do {
            let params = try parameters()
            validation = nil
            applying = true
            await editor.run(command.id, params, expected: version)
            applying = false
            if editor.error == nil { return true }
        } catch { validation = error.localizedDescription }
        refusals += 1
        return false
    }

    func stopPreview() {
        previewTask?.cancel()
        editor?.cancelCommandPreview()
    }

    /// Without the emptied fields, which are their defaults again (`parameters()` reads them so).
    private static func filled(_ values: [String: String]) -> [String: String] {
        values.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func valuesChanged() {
        let now = Self.filled(values) != openedValues || toneParameters != openedTone
        if now != changed { changed = now }
        updatePreview()
    }

    /// The canvas follows 200 ms after the last change (a slider drag renders when it pauses). Preview off, a value that
    /// can't be read or an image that changed: the canvas shows the image as it is.
    private func updatePreview() {
        guard version != nil else { return }
        previewTask?.cancel()
        guard previewParameters != nil else { editor?.cancelCommandPreview(); return }
        previewTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            guard let self, let params = previewParameters else { return }
            editor?.previewCommand(command.id, params)
        }
    }

    private var previewParameters: [String: ImagesJSON]? {
        guard preview, command.enabled, !applying, !isStale else { return nil }
        return try? parameters()
    }
}
