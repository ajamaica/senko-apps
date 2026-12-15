import SwiftUI

/// Rename (Phase 5 Task 8b): F2, the edit menu, the palette. The sheet shows the current name — read from the buffer, never
/// from the server — and a field for the new name (the person's text). Preview asks the server for the rename at the
/// revision and caret the sheet opened on, and shows the engine's preview of it whole (`CodeEditPreviewView`); Rename
/// applies exactly that preview by its handle, once, only after the person has seen the list's end and a second has
/// passed (`CodeEditPreviewGate`). Every refusal says why; Try again asks anew. A server's placeholder is shown as plain
/// text only. Android twin: code/ui/CodeRenameSheet.kt.
@MainActor @Observable
final class CodeRenameModel: Identifiable {
    enum Phase: Equatable {
        case asking
        case input
        case requesting
        case preview
        /// Said plainly; `retry`: Try again can help.
        case refused(message: String, code: String, retry: Bool)
        case done
    }

    let id = UUID()
    let tab: CodeTab.ID
    let buffer: UInt64
    private(set) var revision: UInt64
    private(set) var pos: CodePos
    /// The name as the buffer has it (never the server's text).
    private(set) var currentName = ""
    /// The server's suggestion, plain (shown, never used by itself).
    private(set) var placeholder: String?
    var newName = "" {
        didSet {
            // A preview is for the name it was asked with: another name needs a new one.
            guard newName != oldValue, phase == .preview || isRefused else { return }
            gate.clear()
            phase = .input
        }
    }
    private(set) var phase: Phase = .asking
    let gate = CodeEditPreviewGate()
    /// Whether the sheet may close: not while its apply runs (final review M2), so a partial apply's notice is seen.
    var canClose: Bool { gate.phase != .applying }
    @ObservationIgnored private weak var workspace: CodeWorkspaceModel?
    @ObservationIgnored private let language: CodeLanguageService

    init(workspace: CodeWorkspaceModel, language: CodeLanguageService, tab: CodeTab, pos: CodePos) {
        self.workspace = workspace
        self.language = language
        self.tab = tab.id
        buffer = tab.buffer
        revision = tab.revision
        self.pos = pos
    }

    private var isRefused: Bool { if case .refused = phase { return true } else { return false } }

    /// The name can go to the server: not empty, not the current one.
    var canPreview: Bool {
        phase == .input && !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && newName != currentName
    }

    static func changedMessage() -> String {
        AppLocalized("This file changed since you started renaming, so nothing was changed. Try again.")
    }

    // MARK: Steps

    /// The sheet opened: the server's `prepareRename` gives the range (the name is read from the buffer there) and
    /// maybe a placeholder; a server without it, or one that leaves it to the editor, gives the identifier at the caret.
    func prepare() async {
        phase = .asking
        let answer = await language.request(buffer: buffer, revision: revision, pos: pos, kind: .prepareRename)
        guard let workspace, !workspace.closed else { return }
        guard workspace.tabs.first(where: { $0.id == tab })?.revision == revision else {
            return refuse(Self.changedMessage(), code: "stale", retry: true)
        }
        var name: String?
        switch answer {
        case .result(let json, let answered, let stale) where !stale && answered == revision:
            switch CodePrepareRename(json) {
            case .nothing?:
                return refuse(AppLocalized("Nothing here can be renamed."), code: "nothing", retry: false)
            case .range(let range, let suggested)?:
                name = workspace.bufferText(tab: tab, range: range)
                placeholder = suggested.map { CodeServerText.shown($0, bytes: CodeServerText.itemBytes) }
            case .defaultBehavior?, nil:
                break
            }
        case .result, .notCurrent:
            return refuse(Self.changedMessage(), code: "stale", retry: true)
        case .refused, .failed:
            // A server without prepareRename (or one that didn't answer it): the identifier at the caret.
            break
        }
        let current = name ?? workspace.identifier(tab: tab, at: pos)
        guard let current, !current.isEmpty else {
            return refuse(AppLocalized("Put the caret on a name to rename it."), code: "nothing", retry: false)
        }
        currentName = current
        if newName.isEmpty { newName = current }
        phase = .input
    }

    /// Preview: the server's rename to `newName` at the sheet's revision and caret, then the engine's preview of it.
    func requestPreview() async {
        guard canPreview else { return }
        let name = newName
        phase = .requesting
        gate.clear()
        let answer = await language.request(buffer: buffer, revision: revision, pos: pos, kind: .rename(newName: name))
        guard let workspace, !workspace.closed, phase == .requesting, newName == name else { return }
        switch answer {
        case .result(let json, let answered, let stale) where !stale && answered == revision:
            guard !json.isNull else {
                return refuse(AppLocalized("The language server found nothing to rename here."), code: "nothing", retry: false)
            }
            switch CodeHeldEdit(json) {
            case .edit(let handle)?:
                switch await workspace.previewServerEdit(handle) {
                case .success(let preview):
                    guard phase == .requesting, await gate.show(preview), phase == .requesting, newName == name else { return }
                    phase = .preview
                case .failure(let refusal):
                    guard refusal != .closed else { return }
                    refuse(refusal.message(closedPaths: workspace.closedPaths(refusal.paths)), code: refusal.code,
                           retry: Self.retries(refusal.code))
                }
            case .unavailable(let code)?:
                refuse(CodeEditRefusal(code: code).message(), code: code, retry: false)
            case nil:
                refuse(CodeEditRefusal(code: "badEdit").message(), code: "badEdit", retry: false)
            }
        case .result, .notCurrent:
            refuse(Self.changedMessage(), code: "stale", retry: true)
        case .refused("noServer") where !language.serving(language: workspace.tabs.first { $0.id == tab }?.language ?? ""):
            refuse(CodeEditRefusal(code: "noServer").message(), code: "noServer", retry: false)
        case .refused, .failed:
            refuse(AppLocalized("The language server didn’t answer. Try again."), code: "failed", retry: true)
        }
    }

    /// Rename: the preview shown, applied once by its handle.
    func apply(version: Int) async {
        guard phase == .preview, let preview = gate.preview, let workspace else { return }
        let applied = await gate.apply(version: version) { _ in await workspace.applyServerEdit(preview) }
        if applied {
            phase = .done
        } else if case .refused(let refusal) = gate.phase {
            refuse(refusal.message(closedPaths: workspace.closedPaths(refusal.paths)), code: refusal.code,
                   retry: Self.retries(refusal.code))
        }
    }

    /// Try again: the sheet takes the tab's revision (and the caret, if it moved) now and asks anew.
    func tryAgain() async {
        guard let workspace, let now = workspace.tabs.first(where: { $0.id == tab }) else { return }
        revision = now.revision
        if let head = now.selections.first?.head { pos = head }
        await prepare()
        if phase == .input, canPreview { await requestPreview() }
    }

    private func refuse(_ message: String, code: String, retry: Bool) {
        gate.shownOther()
        phase = .refused(message: message, code: code, retry: retry)
    }

    /// Refusals that can go away when asked again (another revision, a moment later, a new preview).
    static func retries(_ code: String) -> Bool {
        ["stale", "busy", "badRequest", "exists", "linkInPath", "failed", "io", "internal"].contains(code)
    }
}

extension CodeWorkspaceModel {
    /// F2, the edit menu, the palette: the rename sheet for the name at the caret (a running server only).
    func startRename() {
        guard let (tab, language, _) = requireServer(.rename), let head = tab.selections.first?.head else { return }
        dismissPopups()
        dismissIntelligenceNotice()
        let model = CodeRenameModel(workspace: self, language: language, tab: tab, pos: head)
        renaming = model
        Task { await model.prepare() }
    }

    /// The text of `range` in `tab`'s buffer (one line only), or nil.
    func bufferText(tab id: CodeTab.ID, range: CodeLspRange) -> String? {
        guard range.start.line == range.end.line, let cache = caches[id] else { return nil }
        let line = Array(cache.wholeText(range.start.line).utf16)
        let start = Int(range.start.character), end = Int(range.end.character)
        guard start < end, end <= line.count else { return nil }
        return String(decoding: line[start..<end], as: UTF16.self)
    }

    /// The identifier (letters, digits, `_`) the caret is in or next to, from the buffer.
    func identifier(tab id: CodeTab.ID, at pos: CodePos) -> String? {
        guard let cache = caches[id] else { return nil }
        let line = Array(cache.wholeText(pos.line).utf16)
        func isWord(_ unit: UInt16) -> Bool {
            guard let scalar = Unicode.Scalar(unit) else { return false }
            return scalar == "_" || CharacterSet.alphanumerics.contains(scalar)
        }
        var start = min(Int(pos.col), line.count), end = start
        while start > 0, isWord(line[start - 1]) { start -= 1 }
        while end < line.count, isWord(line[end]) { end += 1 }
        return start < end ? String(decoding: line[start..<end], as: UTF16.self) : nil
    }
}

/// The rename sheet. ✕ in Duo's side rail (`SenkoSheetScaffold`). `code.rename`.
struct CodeRenameSheet: View {
    let rename: CodeRenameModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var armTick = 0

    var body: some View {
        @Bindable var rename = rename
        SenkoSheetScaffold(title: "Rename symbol", closeID: "code.rename.close", close: { if rename.canClose { dismiss() } }) {
            content
        } footer: {
            footer
        }
        .interactiveDismissDisabled(!rename.canClose)
        .onChange(of: rename.phase) { _, phase in if phase == .done { dismiss() } }
        .task(id: rename.gate.version) {
            try? await Task.sleep(for: rename.gate.armDelay + .milliseconds(80))
            armTick += 1
        }
        .accessibilityIdentifier("code.rename")
    }

    @ViewBuilder private var content: some View {
        @Bindable var rename = rename
        switch rename.phase {
        case .asking:
            progress(AppLocalized("Asking the language server…"), id: "code.rename.asking")
        default:
            if !rename.currentName.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    label(AppLocalized("Current name"))
                    CodeExactText(rename.currentName, textStyle: .body, accessibilityID: "code.rename.current")
                    if let placeholder = rename.placeholder, placeholder != rename.currentName {
                        label(AppLocalized("The language server suggests"))
                        Text(verbatim: placeholder).senkoMono(.footnote).foregroundStyle(SenkoColor.secondary)
                            .accessibilityIdentifier("code.rename.placeholder")
                    }
                    label(AppLocalized("New name"))
                    TextField(AppLocalized("New name"), text: $rename.newName)
                        .senkoMono(.headline, plain: true)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($focused)
                        .onSubmit { Task { await rename.requestPreview() } }
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(focused ? SenkoColor.ember : SenkoColor.line, lineWidth: SenkoBorder.regular))
                        .disabled(rename.phase == .requesting || rename.gate.phase == .applying)
                        .accessibilityIdentifier("code.rename.field")
                        .codeVisibleLTR()
                }
            }
            switch rename.phase {
            case .requesting:
                progress(AppLocalized("Asking the language server…"), id: "code.rename.requesting")
            case .preview:
                if let preview = rename.gate.preview {
                    CodeEditPreviewView(gate: rename.gate, preview: preview)
                } else if rename.gate.phase == .applying {
                    progress(AppLocalized("Renaming…"), id: "code.rename.applying")
                }
            case .refused(let message, let code, _):
                CodeEditRefusalView(message: message, code: code)
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder private var footer: some View {
        let _ = armTick
        CodeCardFlow {
            CodeEditButton(title: AppLocalized("Cancel"), symbol: "xmark", id: "code.rename.cancel") { dismiss() }
                .disabled(!rename.canClose)
            switch rename.phase {
            case .input, .requesting:
                CodeEditButton(title: AppLocalized("Preview"), symbol: "eye", id: "code.rename.preview", primary: true) {
                    Task { await rename.requestPreview() }
                }
                .disabled(!rename.canPreview)
            case .preview:
                let version = rename.gate.version
                CodeEditButton(title: AppLocalized("Rename"), symbol: "pencil", id: "code.rename.apply", primary: true) {
                    Task { await rename.apply(version: version) }
                }
                .disabled(!rename.gate.canApply(version: version))
            case .refused(_, _, let retry) where retry:
                CodeEditButton(title: AppLocalized("Try again"), symbol: "arrow.clockwise", id: "code.rename.tryAgain", primary: true) {
                    Task { await rename.tryAgain() }
                }
            default:
                EmptyView()
            }
        }
    }

    private func progress(_ text: String, id: String) -> some View {
        HStack(spacing: 8) {
            SenkoSpinner()
            Text(verbatim: text).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
        }
        .accessibilityIdentifier(id)
    }

    private func label(_ text: String) -> some View {
        Text(verbatim: text).senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.secondary)
    }
}
