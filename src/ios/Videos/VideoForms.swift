import SwiftUI
import UIKit

// The editor's open form: which one it is, where it goes, its header, and the ways it opens, applies and closes. The form's
// own view is in VideoTools.swift and its neighbours, and its unsaved values are in `VideoFormDrafts`.

/// What a form tells its header, which is the shell's.
struct VideoFormState: Equatable {
    /// Its values can be applied.
    var canApply = false
    /// It holds a change that closing it would lose.
    var changed = false
}

/// The unsaved values of the open form, kept off its view: a layout change moves a form between the panel, the inspector
/// and a sheet (a new view), and the values typed so far go with it. Keys are `<session>/<name>`: the session is a command's
/// id, `tools`, or `tools/cmd:<id>` for one opened from All editing commands. `open` drops every other form's values, so a
/// form opened again starts fresh.
@MainActor @Observable
final class VideoFormDrafts {
    static let tools = "tools"
    static func tools(_ command: VideoCommand) -> String { "\(tools)/cmd:\(command.id)" }

    private var values: [String: Any] = [:]

    func open(_ form: String?) {
        leave { key in form.map { key.hasPrefix($0 + "/") } ?? false }
    }
    /// Drops every value under `prefix` (a page or a form that was left) and what its form told its header.
    func leave(_ prefix: String) { leave { !$0.hasPrefix(prefix) } }
    private func leave(keeping keeps: (String) -> Bool) {
        values = values.filter { keeps($0.key) }
        typing = typing.filter { keeps($0.key) }
        forms = forms.filter { keeps($0.key + "/") }
        applies = applies.filter { keeps($0.key + "/") }
        countTyping()
    }

    func value<Value>(for key: String, as type: Value.Type = Value.self) -> Value? {
        guard let stored = values[key] else { return nil }
        return stored as? Value
    }
    func set<Value>(_ key: String, _ value: Value) { values[key] = value }

    // MARK: The form's header

    private var forms: [String: VideoFormState] = [:]
    @ObservationIgnored private var applies: [String: () -> Void] = [:]

    func state(_ session: String) -> VideoFormState { forms[session] ?? VideoFormState() }
    /// The form of `session` as it is now, and what its Apply does.
    func report(_ session: String, _ state: VideoFormState, apply: (() -> Void)? = nil) {
        if forms[session] != state { forms[session] = state }
        applies[session] = apply
    }
    func apply(_ session: String) -> (() -> Void)? { applies[session] }

    // MARK: Typing and focus

    /// Text typed in a field and not yet committed (`<session>/typing.<id>`), apart from `values` so a keystroke redraws
    /// nothing that reads the drafts.
    @ObservationIgnored private var typing: [String: Any] = [:]
    /// The sessions with such text, which is as good as a change.
    private var typingSessions: Set<String> = []
    @ObservationIgnored private var focused: [String: Set<UUID>] = [:]
    @ObservationIgnored private var shown: [String: Set<UUID>] = [:]

    private static let typingMark = "/typing."
    static func typingKey(_ session: String, _ field: String) -> String { session + typingMark + field }
    private func countTyping() {
        let now = Set(typing.keys.compactMap { key in key.range(of: Self.typingMark).map { String(key[..<$0.lowerBound]) } })
        if now != typingSessions { typingSessions = now }
    }
    func isTyping(_ session: String) -> Bool { typingSessions.contains(session) }

    /// A view of `key` (a color row by its id) is on screen in one host.
    func setShown(_ key: String, _ id: UUID, _ on: Bool) {
        if on { shown[key, default: []].insert(id) } else { shown[key]?.remove(id) }
    }
    func isShown(_ key: String) -> Bool { !(shown[key]?.isEmpty ?? true) }

    func typing<Value>(_ key: String, as type: Value.Type = Value.self) -> Value? { typing[key] as? Value }
    func setTyping<Value>(_ key: String, _ value: Value?) {
        typing[key] = value
        countTyping()
    }
    /// A field of `key` took (`on`) or lost the keyboard, in one host.
    func setFocused(_ key: String, _ id: UUID, _ on: Bool) {
        if on { focused[key, default: []].insert(id) } else { focused[key]?.remove(id) }
    }
    /// A form field has the keyboard: a field shown again after a layout change leaves it there.
    var anyFocused: Bool { focused.values.contains { !$0.isEmpty } }
}

extension VideosModel {
    // MARK: What is open

    /// The open form's drafts and the inspector follow this id.
    private var openFormID: String? { selectedCommand?.id ?? (toolsOpen ? VideoFormDrafts.tools : nil) }
    /// The draft session of the form on top.
    private var formSession: String? {
        selectedCommand?.id ?? (toolsOpen ? toolsCommand.map(VideoFormDrafts.tools) ?? VideoFormDrafts.tools : nil)
    }
    /// The form on top holds something its closing would lose.
    var formChangeWaits: Bool {
        guard let formSession else { return false }
        return drafts.state(formSession).changed || drafts.isTyping(formSession)
    }
    /// Where the open form or the Clip panel goes.
    var formPlacement: StudioPanelPlacement { VideoInspectorRules.placement(form: selectedCommand?.id, mode: layoutMode) }
    /// A form or the Clip panel is up, wherever it goes.
    var formUp: Bool { formOpen || openPanel == .clip }

    /// Whether a form's host is the one the editor shows now. A view leaving a host that is no longer live moved (a layout
    /// change) or hid (another inspector tab); one leaving the live host really went.
    func formHostIsLive(_ host: StudioPanelPlacement) -> Bool {
        host == formPlacement && (host != .inspector || inspectorTab == .properties)
    }

    // MARK: Its header

    /// The shell's panel; nil while nothing is open and where the form is in the inspector or a sheet.
    var shellPanel: StudioPanel? { formPlacement == .inPlace ? formHeader : nil }

    /// The open form's title and buttons, the same in the panel, the inspector and a sheet: Cancel and Apply for a command,
    /// Close for a tool whose controls write at once.
    var formHeader: StudioPanel? {
        if let command = selectedCommand {
            let atOnce = [Self.titlePanelCommand.id, Self.transitionPanelCommand.id].contains(command.id)
            return header(command.id, videoFormTitle(command), atOnce ? .tool : commandKind(command.id))
        }
        if toolsOpen {
            if let command = toolsCommand {
                let session = VideoFormDrafts.tools(command)
                return header(session, videoFormTitle(command), commandKind(session))
            }
            guard let toolsPage else { return header(VideoFormDrafts.tools, "Editing tools", .tool) }
            return header(VideoFormDrafts.tools, toolsPage.title, .tool) { [weak self] in self?.toolsPage = nil }
        }
        return openPanel == .clip ? header("clip", "Clip", .tool) : nil
    }

    private func header(_ id: String, _ title: LocalizedStringKey, _ kind: StudioPanel.Kind, back: (() -> Void)? = nil) -> StudioPanel {
        StudioPanel(id: "videos.panel.\(id)", title: title, kind: kind, room: .replacesWorkspace, contentScrolls: true, back: back) { [weak self] in
            self?.cancelForm()
        }
    }

    private func commandKind(_ session: String) -> StudioPanel.Kind {
        .command(canApply: !editsRefused && !formApplying && (drafts.state(session).canApply || drafts.isTyping(session))) { [weak self] in
            self?.applyForm()
        }
    }

    // MARK: Opening

    /// Opens a command's form in place of whatever is open.
    func choose(_ id: String) {
        closeForms()
        openForm(id)
    }
    /// Opens a command's form over what it was asked from, which its closing goes back to.
    func openForm(_ id: String) { selectedCommand = commands.first { $0.id == id } }
    func openTools() {
        closeForms()
        toolsOpen = true
    }
    /// Media's sheet or the Clip panel; in wide their inspector tab.
    func show(_ panel: VideoPanel) {
        if layoutMode == .wide {
            if panel == .clip { closeForms() }
            inspectorTab = VideoInspectorRules.tab(for: panel)
        } else {
            closeForms()
            openPanel = panel
        }
    }

    // MARK: Closing

    /// Cancel and Close: back to what the form was opened from. Not while its Apply runs.
    func cancelForm() {
        if !formApplying { closeForm() }
    }
    /// A form closes itself (it applied, its title went): nothing when another is open by now.
    func closeForm(_ session: String) {
        if formSession == session { closeForm() }
    }
    private func closeForm() {
        if selectedCommand != nil { selectedCommand = nil }
        else if toolsCommand != nil { toolsCommand = nil }
        else if toolsOpen { toolsOpen = false }
        else { openPanel = nil }
    }
    /// Closes every form, Editing tools, the Clip panel and Media.
    func closeForms() {
        selectedCommand = nil
        toolsOpen = false
        openPanel = nil
    }

    /// The open form changed: the one that closed ends what it had going, at once and whichever host showed it: the
    /// eyedropper, a Title panel typing session (and a change waiting for its debounce), and its mask or points on the
    /// preview (only its own: a shape the next form shows is never touched).
    func formChanged() {
        let closed = formGeneration
        formGeneration += 1
        formApplying = false
        drafts.open(openFormID)
        if openFormID != nil, layoutMode == .wide { inspectorTab = .properties }
        endSampling()
        if titleEditing?.inline == false { endTitleEditing() }
        flushTitleWrite()
        endPreviewShape(owner: closed)
    }

    // MARK: Applying

    /// The header's Apply. What is still being typed is committed first, as leaving its field does. The form closes when it
    /// has applied; one that failed stays as it was, and `error` says why.
    func applyForm() {
        guard let session = formSession, !formApplying else { return }
        guard drafts.isTyping(session) else { return runApply(session) }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let generation = formGeneration
        Task { [weak self] in
            let end = ContinuousClock.now + .milliseconds(500)
            while let self, self.formGeneration == generation, self.drafts.isTyping(session) || !self.drafts.state(session).canApply,
                  ContinuousClock.now < end {
                try? await Task.sleep(for: .milliseconds(16))
            }
            guard let self, self.formGeneration == generation, self.formSession == session, !self.formApplying, !self.drafts.isTyping(session)
            else { return }
            self.runApply(session)
        }
    }

    private func runApply(_ session: String) {
        guard !editsRefused, drafts.state(session).canApply, let apply = drafts.apply(session) else { return }
        apply()
        // It has started, or waits for a title on its way.
        formApplying = formSession == session && (busy || titleQueue != nil)
    }
}

/// A form's title: the curated table's, else the engine's label.
func videoFormTitle(_ command: VideoCommand) -> LocalizedStringKey {
    command.id == "effects.setParam" ? "Effect controls" : videoKey(videoCommandTitle(command))
}
