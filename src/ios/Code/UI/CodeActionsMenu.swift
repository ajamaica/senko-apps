import SwiftUI

/// One code action as the engine shaped it: the server's title (plain), its kind, and what it can do here — an edit to
/// preview (`edit`), an action the server resolves first (`action`), or nothing Code runs: a `disabled` reason (the
/// server's text) or `unavailable` (Senko's code: `runsCommand` for an action that only runs a server command, which
/// Code never does; `noEdit`; Held's codes). No command, argument or data crosses. Android twin:
/// code/core/CodeEditTypes.kt `CodeCodeAction`.
struct CodeCodeAction: Decodable, Equatable, Sendable {
    let title: String
    let kind: String?
    let isPreferred: Bool
    let disabled: String?
    let edit: String?
    let unavailable: String?
    let commandSkipped: Bool
    let action: String?

    private enum CodingKeys: String, CodingKey { case title, kind, isPreferred, disabled, edit, unavailable, commandSkipped, action }

    init(title: String, kind: String? = nil, isPreferred: Bool = false, disabled: String? = nil, edit: String? = nil,
         unavailable: String? = nil, commandSkipped: Bool = false, action: String? = nil) {
        self.title = title
        self.kind = kind
        self.isPreferred = isPreferred
        self.disabled = disabled
        self.edit = edit
        self.unavailable = unavailable
        self.commandSkipped = commandSkipped
        self.action = action
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        isPreferred = (try? c.decodeIfPresent(Bool.self, forKey: .isPreferred)) ?? false
        disabled = try? c.decodeIfPresent(String.self, forKey: .disabled)
        edit = try? c.decodeIfPresent(String.self, forKey: .edit)
        unavailable = try? c.decodeIfPresent(String.self, forKey: .unavailable)
        commandSkipped = (try? c.decodeIfPresent(Bool.self, forKey: .commandSkipped)) ?? false
        action = try? c.decodeIfPresent(String.self, forKey: .action)
    }

    /// The person can choose it: an edit to preview, or an action to resolve; never a disabled one, never a command.
    var choosable: Bool { disabled == nil && unavailable == nil && (edit != nil || action != nil) }

    /// Why it can't be chosen, said plainly (a server's reason as its plain text).
    var reason: String? {
        if let disabled { return AppLocalized("Not available: \(CodeServerText.shown(disabled, bytes: CodeServerText.itemBytes))") }
        guard let unavailable else { return choosable ? nil : AppLocalized("The language server offered no change for this.") }
        return Self.reason(unavailable)
    }

    static func reason(_ code: String) -> String {
        switch code {
        case "runsCommand": AppLocalized("This action only runs a command on the language server, and Code never runs those.")
        case "noEdit": AppLocalized("The language server offered no change for this.")
        default: CodeEditRefusal(code: code).message()
        }
    }

    /// The title as shown: the server's text, plain, capped.
    var shownTitle: String { CodeServerText.shown(title, bytes: CodeServerText.itemBytes) }

    /// The list's order: choosable first; within them preferred, then quick fixes, then the rest; the server's order
    /// otherwise.
    static func ordered(_ actions: [CodeCodeAction]) -> [CodeCodeAction] {
        func rank(_ action: CodeCodeAction) -> Int {
            if !action.choosable { return 3 }
            if action.isPreferred { return 0 }
            if action.kind == "quickfix" || action.kind?.hasPrefix("quickfix.") == true { return 1 }
            return 2
        }
        return actions.enumerated().sorted { a, b in
            rank(a.element) != rank(b.element) ? rank(a.element) < rank(b.element) : a.offset < b.offset
        }.map(\.element)
    }

    /// An answer's list: actions that don't read are dropped, the rest survive.
    static func list(_ json: CodeJSON) -> [CodeCodeAction]? {
        guard case .array(let items) = json else { return json.isNull ? [] : nil }
        return items.compactMap { $0.decode(CodeCodeAction.self) }
    }
}

/// Code actions (⌘., the edit menu, the palette) and Organize imports (⌥⇧O, the palette), Phase 5 Task 9b: the server's
/// actions at the selection, listed with the ones Code can't run disabled and their reason in plain words (an action
/// that would only run a server command is one: Code never runs those, there is no "run anyway"). Choosing one previews
/// its edit whole and applies it through the same gate as rename. Results are used only for the tab and revision they
/// were asked at. Android twin: code/ui/CodeActionsMenu.kt.
@MainActor @Observable
final class CodeActionsModel: Identifiable {
    enum Purpose: Equatable { case actions, organizeImports }

    enum Phase: Equatable {
        case loading
        case list([CodeCodeAction])
        /// Resolving or previewing the chosen action.
        case working(CodeCodeAction)
        case preview(CodeCodeAction)
        case refused(message: String, code: String, retry: Bool)
        case done
    }

    let id = UUID()
    let purpose: Purpose
    let tab: CodeTab.ID
    let buffer: UInt64
    private(set) var revision: UInt64
    private(set) var selection: CodeSel
    private(set) var phase: Phase = .loading
    let gate = CodeEditPreviewGate()
    /// Whether the sheet may close: not while its apply runs (final review M2), so a partial apply's notice is seen.
    var canClose: Bool { gate.phase != .applying }
    @ObservationIgnored private weak var workspace: CodeWorkspaceModel?
    @ObservationIgnored private let language: CodeLanguageService
    @ObservationIgnored private let serverName: String

    /// `range`: the text asked about (the lightbulb's whole line); the tab's selection otherwise.
    init(workspace: CodeWorkspaceModel, language: CodeLanguageService, tab: CodeTab, purpose: Purpose, range: CodeSel? = nil) {
        self.workspace = workspace
        self.language = language
        self.purpose = purpose
        self.tab = tab.id
        buffer = tab.buffer
        revision = tab.revision
        selection = range ?? tab.selections.first ?? CodeSel(caret: CodePos(line: 0, col: 0))
        serverName = language.row(forLanguage: tab.language).map { CodeVisibleText.plain($0.displayName) } ?? ""
    }

    var title: String { purpose == .actions ? CodeShortcuts.title(.codeActions) : CodeShortcuts.title(.organizeImports) }

    /// Asks the server for its actions at the selection (or, for Organize imports, the file's).
    func load() async {
        phase = .loading
        gate.clear()
        let start = min(selection.anchor, selection.head), end = max(selection.anchor, selection.head)
        let kind: CodeLspKind = purpose == .actions ? .codeActions(end: end, only: []) : .organizeImports
        let answer = await language.request(buffer: buffer, revision: revision, pos: start, kind: kind)
        guard let workspace, !workspace.closed else { return }
        switch answer {
        case .result(let json, let answered, let stale) where !stale && answered == revision:
            guard workspace.tabs.first(where: { $0.id == tab })?.revision == revision else { return changed() }
            guard let actions = CodeCodeAction.list(json) else { return refuse(CodeEditRefusal(code: "badEdit").message(), code: "badEdit", retry: false) }
            phase = .list(CodeCodeAction.ordered(actions))
        case .result, .notCurrent:
            changed()
        case .refused("noServer") where language.serving(language: workspace.tabs.first { $0.id == tab }?.language ?? ""):
            refuse(AppLocalized("Not supported by \(serverName)."), code: "notSupported", retry: false)
        case .refused("noServer"):
            refuse(CodeEditRefusal(code: "noServer").message(), code: "noServer", retry: false)
        case .refused, .failed:
            refuse(AppLocalized("The language server didn’t answer. Try again."), code: "failed", retry: true)
        }
    }

    /// The person chose `action`: resolved first if the server resolves actions, then its edit previewed whole.
    func choose(_ action: CodeCodeAction) async {
        guard action.choosable, case .list = phase, let workspace else { return }
        phase = .working(action)
        var chosen = action
        if chosen.edit == nil, let handle = chosen.action {
            let answer = await language.request(buffer: buffer, revision: revision, pos: min(selection.anchor, selection.head),
                                                kind: .codeActionResolve(handle))
            guard !workspace.closed, phase == .working(action) else { return }
            switch answer {
            case .result(let json, let answered, let stale) where !stale && answered == revision:
                guard let resolved = json.decode(CodeCodeAction.self) else { return refuse(CodeCodeAction.reason("noEdit"), code: "noEdit", retry: false) }
                chosen = resolved
            case .result, .notCurrent:
                return changed()
            case .refused, .failed:
                return refuse(AppLocalized("The language server didn’t answer. Try again."), code: "failed", retry: true)
            }
        }
        guard let handle = chosen.edit, chosen.unavailable == nil, chosen.disabled == nil else {
            return refuse(chosen.reason ?? CodeCodeAction.reason("noEdit"), code: chosen.unavailable ?? "noEdit", retry: false)
        }
        switch await workspace.previewServerEdit(handle) {
        case .success(let preview):
            guard phase == .working(action), await gate.show(preview), phase == .working(action) else { return }
            phase = .preview(chosen)
        case .failure(let refusal):
            guard refusal != .closed else { return }
            refuse(refusal.message(closedPaths: workspace.closedPaths(refusal.paths)), code: refusal.code,
                   retry: CodeRenameModel.retries(refusal.code))
        }
    }

    /// Apply: the preview shown, once, by its handle.
    func apply(version: Int) async {
        guard case .preview = phase, let preview = gate.preview, let workspace else { return }
        let applied = await gate.apply(version: version) { _ in await workspace.applyServerEdit(preview) }
        if applied {
            phase = .done
        } else if case .refused(let refusal) = gate.phase {
            refuse(refusal.message(closedPaths: workspace.closedPaths(refusal.paths)), code: refusal.code,
                   retry: CodeRenameModel.retries(refusal.code))
        }
    }

    /// Try again: the actions asked anew at the tab's revision and selection now.
    func tryAgain() async {
        guard let workspace, let now = workspace.tabs.first(where: { $0.id == tab }) else { return }
        revision = now.revision
        if let first = now.selections.first { selection = first }
        await load()
    }

    private func changed() {
        refuse(AppLocalized("This file changed while the language server was asked, so nothing was changed. Try again."), code: "stale", retry: true)
    }

    private func refuse(_ message: String, code: String, retry: Bool) {
        gate.shownOther()
        phase = .refused(message: message, code: code, retry: retry)
    }
}

extension CodeWorkspaceModel {
    /// ⌘., the edit menu, the palette: the server's actions at the selection.
    func startCodeActions(organize: Bool = false, range: CodeSel? = nil) {
        let command: CodeCommandID = organize ? .organizeImports : .codeActions
        guard let (tab, language, _) = requireServer(command) else { return }
        dismissPopups()
        dismissIntelligenceNotice()
        let model = CodeActionsModel(workspace: self, language: language, tab: tab, purpose: organize ? .organizeImports : .actions,
                                     range: range)
        codeActions = model
        Task { await model.load() }
    }
}

/// The code actions sheet: the list (choosable first; disabled ones dimmed with their reason; an action whose server
/// command Code skips says so), then the chosen action's preview with Apply. ✕ in Duo's side rail. `code.actions`.
struct CodeActionsSheet: View {
    let actions: CodeActionsModel
    @Environment(\.dismiss) private var dismiss
    @State private var armTick = 0

    var body: some View {
        SenkoSheetScaffold(title: actions.purpose == .actions ? "Code actions" : "Organize imports", closeID: "code.actions.close",
                           close: { if actions.canClose { dismiss() } }) {
            content
        } footer: {
            footer
        }
        .interactiveDismissDisabled(!actions.canClose)
        .onChange(of: actions.phase) { _, phase in if phase == .done { dismiss() } }
        .task(id: actions.gate.version) {
            try? await Task.sleep(for: actions.gate.armDelay + .milliseconds(80))
            armTick += 1
        }
        .accessibilityIdentifier("code.actions")
    }

    @ViewBuilder private var content: some View {
        switch actions.phase {
        case .loading:
            progress(AppLocalized("Asking the language server…"), id: "code.actions.loading")
        case .list(let list):
            if list.isEmpty {
                Label(AppLocalized("No code actions here."), systemImage: "lightbulb.slash")
                    .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                    .accessibilityIdentifier("code.actions.empty")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(list.enumerated()), id: \.offset) { index, action in row(action, index: index) }
                }
            }
        case .working(let action):
            chosenTitle(action)
            progress(AppLocalized("Asking the language server…"), id: "code.actions.working")
        case .preview(let action):
            chosenTitle(action)
            if action.commandSkipped { skippedNote }
            if let preview = actions.gate.preview {
                CodeEditPreviewView(gate: actions.gate, preview: preview)
            } else if actions.gate.phase == .applying {
                progress(AppLocalized("Applying…"), id: "code.actions.applying")
            }
        case .refused(let message, let code, _):
            CodeEditRefusalView(message: message, code: code)
        case .done:
            EmptyView()
        }
    }

    private func row(_ action: CodeCodeAction, index: Int) -> some View {
        Button { Task { await actions.choose(action) } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: action.choosable ? (action.isPreferred ? "star" : "lightbulb") : "nosign")
                    .foregroundStyle(action.choosable ? SenkoColor.ember : SenkoColor.secondary).frame(width: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: action.shownTitle).senkoType(.body, emphasis: true)
                        .foregroundStyle(action.choosable ? SenkoColor.ink : SenkoColor.secondary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if let kind = action.kind, !kind.isEmpty {
                        Text(verbatim: CodeServerText.shown(kind, bytes: 256)).senkoMono(.micro)
                            .foregroundStyle(SenkoColor.secondary)
                    }
                    if let reason = action.reason {
                        Text(verbatim: reason).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("code.actions.reason.\(index)")
                    } else if action.commandSkipped {
                        Text(verbatim: AppLocalized("Its server command is not run; only its change can be applied."))
                            .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!action.choosable)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.actions.row.\(index)")
    }

    private var skippedNote: some View {
        Label(AppLocalized("Its server command is not run; only its change can be applied."), systemImage: "info.circle")
            .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            .accessibilityIdentifier("code.actions.commandSkipped")
    }

    private func chosenTitle(_ action: CodeCodeAction) -> some View {
        Label { Text(verbatim: action.shownTitle).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "lightbulb") }
            .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
            .accessibilityIdentifier("code.actions.chosen")
    }

    @ViewBuilder private var footer: some View {
        let _ = armTick
        CodeCardFlow {
            CodeEditButton(title: AppLocalized("Cancel"), symbol: "xmark", id: "code.actions.cancel") { dismiss() }
                .disabled(!actions.canClose)
            switch actions.phase {
            case .preview:
                let version = actions.gate.version
                CodeEditButton(title: AppLocalized("Apply"), symbol: "checkmark", id: "code.actions.apply", primary: true) {
                    Task { await actions.apply(version: version) }
                }
                .disabled(!actions.gate.canApply(version: version))
            case .refused(_, _, let retry) where retry:
                CodeEditButton(title: AppLocalized("Try again"), symbol: "arrow.clockwise", id: "code.actions.tryAgain", primary: true) {
                    Task { await actions.tryAgain() }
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
}
