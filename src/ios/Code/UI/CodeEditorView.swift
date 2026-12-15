import SwiftUI

/// The Code column for the active tab: its notice (`SenkoBanner`), the find bar (`CodeFindBar`), the text view (or, for a binary file, an empty
/// state), and the status line. Android twin: code/ui/CodeEditor.kt's screen part.
struct CodeEditorView: View {
    let model: CodeWorkspaceModel
    let commands: CodeCommands
    /// A hardware keyboard is attached: the keyboard bar stays away.
    let hardwareKeyboard: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let notice = model.intelligenceNotice {
                CodeIntelligenceNoticeBar(notice: notice, openServer: {
                    model.dismissIntelligenceNotice()
                    commands.run(.languageServer)
                }, close: { model.dismissIntelligenceNotice() })
            }
            if model.peekShown, let peek = model.peek {
                // A file outside the project, read-only: never the editor's buffer, never Senko's.
                CodePeekView(model: model, peek: peek)
            } else if let tab = model.active {
                if let notice = tab.notice, notice != .binary {
                    CodeEditorBanner(notice: notice, fileName: tab.name, reload: { Task { await model.reload() } },
                                     keepMine: { Task { await model.keepMine() } }, retry: { Task { await model.retrySave() } })
                        .padding(.top, 8)
                        .background(SenkoColor.paper)
                }
                if tab.kind == .binary {
                    CodeBinaryNotice { Task { _ = await model.closeTab(tab.id) } }
                } else {
                    if let senko = model.senko { CodePendingSuggestionBar(host: senko, model: model, path: tab.path) }
                    if commands.find.isOpen { CodeFindBar(find: commands.find, commands: commands) }
                    CodeTextHost(model: model, commands: commands, hardwareKeyboard: hardwareKeyboard)
                        .overlay(alignment: .topLeading) { wordList }
                        .overlay(alignment: .topLeading) { serverPopups }
                }
                CodeStatusLine(language: tab.kind == .binary ? AppLocalized("Binary") : CodeStatusLine.languageName(tab.language),
                               caret: tab.kind == .binary ? nil : tab.selections.first?.head,
                               readOnly: tab.kind == .readOnly, state: saveState(tab),
                               server: tab.kind == .binary ? nil : model.language?.status(forLanguage: tab.language),
                               openServer: { commands.run(.languageServer) },
                               problems: model.diagnostics.counts, openProblems: { commands.run(.problems) })
            } else if model.loading {
                SenkoSpinner().frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityIdentifier("code.editor.loading")
            } else {
                SenkoEmptyState(title: "No file open", message: "Files you open in this project show here.",
                                symbol: "doc.text") { EmptyView() }
                    .accessibilityIdentifier("code.editor.empty")
            }
        }
        // Find follows the buffer: typing, undo and another tab move its matches.
        .onChange(of: model.active?.revision) { commands.find.bufferChanged() }
        .onChange(of: model.activeTab) { commands.find.bufferChanged() }
        // Senko's waiting changes are outlined in ember where they apply; the outline follows the typing.
        .onChange(of: pendingKey, initial: true) { model.refreshPendingOutline() }
    }

    /// Word completion's list, under the caret (kept inside the editor's width).
    @ViewBuilder private var wordList: some View {
        if let shown = model.words, shown.tab == model.activeTab, let anchor = model.wordAnchor() {
            GeometryReader { proxy in
                let x = max(0, min(anchor.minX, proxy.size.width - 268))
                let below = anchor.maxY + 4
                let height = CGFloat(min(shown.words.count, CodeWordSuggestions.maxRows)) * 45
                let y = below + height > proxy.size.height ? max(0, anchor.minY - height - 4) : below
                CodeWordCompletionList(words: shown.words, selected: shown.selected) { model.acceptWord($0) }
                    .offset(x: x, y: y)
            }
        }
    }

    /// A running server's list under the caret (above it without room), its signature help over the caret's line, and
    /// the Info card under (or over) its position; each kept inside the editor's width.
    @ViewBuilder private var serverPopups: some View {
        GeometryReader { proxy in
            if let signature = model.signature, signature.tab == model.activeTab, let caret = model.active?.selections.first?.head,
               let anchor = model.anchor(at: caret) {
                CodeSignatureBanner(help: signature.help)
                    .frame(maxWidth: max(120, proxy.size.width - 16), alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                    .offset(x: max(8, min(anchor.minX - 12, proxy.size.width * 0.4)),
                            y: min(max(0, anchor.minY - 36), max(0, proxy.size.height - 40)))
            }
            if let shown = model.completion, shown.tab == model.activeTab, let anchor = model.anchor(at: shown.caret) {
                let width = CodeCompletionPopup.width
                let height = CGFloat(min(shown.shown.count, CodeCompletionShown.maxRows)) * CodeCompletionPopup.rowHeight + 2
                let below = anchor.maxY + 4
                let y = min(below + height > proxy.size.height ? max(0, anchor.minY - height - 4) : below,
                            max(0, proxy.size.height - height))
                CodeCompletionPopup(shown: shown) { model.acceptCompletion($0) }
                    .offset(x: max(0, min(anchor.minX, proxy.size.width - width - 8)), y: y)
            }
            if let hover = model.hover, hover.tab == model.activeTab, let anchor = model.anchor(at: hover.pos) {
                let width = min(CodeHoverCard.maxWidth, proxy.size.width - 16)
                let below = anchor.maxY + 6
                let y = min(below + CodeHoverCard.maxHeight > proxy.size.height ? max(0, anchor.minY - CodeHoverCard.maxHeight - 6) : below,
                            max(0, proxy.size.height - CodeHoverCard.maxHeight))
                CodeHoverCard(shown: hover) { model.dismissPopups() }
                    .frame(width: width)
                    .offset(x: max(8, min(anchor.minX - 16, proxy.size.width - width - 8)), y: y)
            }
        }
    }

    /// What the outline depends on: the file, its revision and the suggestions waiting for it.
    private var pendingKey: String {
        guard let tab = model.active, let senko = model.senko else { return "" }
        let ids = senko.pending.pending(path: tab.path).map(\.id).joined(separator: ",")
        return ids.isEmpty ? "" : "\(tab.path)|\(tab.revision)|\(ids)"
    }

    private func saveState(_ tab: CodeTab) -> CodeStatusLine.SaveState {
        if tab.kind != .text { return .none }
        if tab.notice == .diskChanged || tab.notice == .deletedOnDisk || tab.notice == .saveFailed || tab.notice == .linkInPath { return .notSaved }
        return tab.dirty ? .edited : .saved
    }
}

/// `CodeTextView` in SwiftUI; the model drives it, and `commands` gives it the keyboard bar and the shortcuts.
private struct CodeTextHost: UIViewRepresentable {
    let model: CodeWorkspaceModel
    let commands: CodeCommands
    let hardwareKeyboard: Bool

    func makeUIView(context: Context) -> CodeTextView {
        let view = CodeTextView(frame: .zero)
        model.connect(view)
        commands.connect(view)
        view.showsKeyboardBar = !hardwareKeyboard
        return view
    }

    func updateUIView(_ view: CodeTextView, context: Context) {
        view.showsKeyboardBar = !hardwareKeyboard
        view.keyboardBar?.refresh()
    }

    func makeCoordinator() -> CodeWorkspaceModel { model }

    /// The view leaves the screen (a layout switch, another phone tab): its composition is dropped, never sent, and its
    /// caret and first line stay with the tab.
    static func dismantleUIView(_ view: CodeTextView, coordinator model: CodeWorkspaceModel) {
        model.disconnect(view)
    }
}
