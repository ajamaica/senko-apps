import SwiftUI

/// The device's own completion (no language server needed): after the person types identifier characters, the words of
/// the open buffers that start with what is before the caret (`SE_WORD_COMPLETE`), asked 150 ms after the last
/// keystroke, off the main thread, and shown only while the tab is still at the revision and caret they were asked for.
/// A tap on a word replaces the typed prefix with it as one typing step; anything else typed, a caret move or another
/// tab closes the list. Android twin: code/ui/CodeWordCompletion.kt.
struct CodeWordSuggestions: Equatable {
    let tab: CodeTab.ID
    let buffer: UInt64
    let revision: UInt64
    /// From where the prefix starts to the caret: what a chosen word replaces.
    let start: CodePos
    let end: CodePos
    let words: [String]
    /// The row Return or Tab puts in (↑ / ↓ move it).
    var selected = 0

    /// The rows shown at most.
    static let maxRows = 8
    /// Typed identifier characters before the list is asked for.
    static let minPrefix = 2
    static let debounce: Duration = .milliseconds(150)

    /// Whether `text` (one typed insert) is made only of identifier characters (letters, digits, `_`).
    static func isIdentifier(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { $0 == "_" || $0.properties.isAlphabetic || $0.properties.numericType != nil }
    }
}

extension CodeWorkspaceModel {
    /// A typed command ran: identifier characters ask for words (debounced); anything else closes the list.
    func wordCompletionAfter(_ command: CodeCommand) {
        wordTask?.cancel()
        wordTask = nil
        guard !acceptingWord, case .insert(let text) = command, CodeWordSuggestions.isIdentifier(text), let language,
              let tab = active, tab.kind == .text, let caret = tab.selections.first, caret.anchor == caret.head,
              tab.selections.count == 1 else {
            if words != nil { words = nil }
            return
        }
        let id = tab.id, buffer = tab.buffer, revision = tab.revision, pos = caret.head
        wordTask = Task { [weak self] in
            do { try await Task.sleep(for: CodeWordSuggestions.debounce) } catch { return }
            guard let self, !Task.isCancelled else { return }
            let answer = await language.wordComplete(buffer: buffer, revision: revision, pos: pos)
            guard !Task.isCancelled, let answer, let now = self.active, now.id == id, now.revision == revision,
                  now.selections.first?.head == pos, answer.range.end == pos,
                  answer.prefix.count >= CodeWordSuggestions.minPrefix, !answer.items.isEmpty else {
                if !Task.isCancelled, self.words != nil { self.words = nil }
                return
            }
            self.words = CodeWordSuggestions(tab: id, buffer: buffer, revision: revision, start: answer.range.start,
                                             end: answer.range.end, words: answer.items.prefix(CodeWordSuggestions.maxRows).map(\.label))
        }
    }

    /// The person tapped `word`: it replaces the typed prefix, as one typing step, if the tab is still where the list was
    /// asked for (else the list just closes).
    func acceptWord(_ word: String) {
        guard let shown = words, let tab = active, tab.id == shown.tab, tab.revision == shown.revision,
              tab.selections.first?.head == shown.end, let view else {
            words = nil
            return
        }
        words = nil
        view.selections = [CodeSel(anchor: shown.start, head: shown.end)]
        acceptingWord = true
        defer { acceptingWord = false }
        perform(.insert(word))
    }

    func dismissWords() {
        wordTask?.cancel()
        wordTask = nil
        if words != nil { words = nil }
    }

    /// Where the list goes: under the caret, in the text view's visible frame.
    func wordAnchor() -> CGRect? {
        guard let shown = words else { return nil }
        return anchor(at: shown.end)
    }

    /// `pos`'s caret rectangle in the text view's visible frame (where a list, a banner or a card goes).
    func anchor(at pos: CodePos) -> CGRect? {
        guard let view else { return nil }
        return view.caretRect(at: view.display(pos)).offsetBy(dx: -view.contentOffset.x, dy: -view.contentOffset.y)
    }
}

/// The words, under the caret: up to eight 44-point rows, each a button with an icon and the word as the file has it
/// (plain text). The list is `code.completion.words`; rows are `code.completion.word.<n>`.
struct CodeWordCompletionList: View {
    let words: [String]
    /// The row Return or Tab puts in (a hardware keyboard's ↑ / ↓ move it).
    var selected = 0
    let choose: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                Button { choose(word) } label: {
                    Label { Text(verbatim: CodeVisibleText.plain(word)).lineLimit(1) } icon: { Image(systemName: "textformat.abc") }
                        .senkoMono(.headline, plain: true)
                        .foregroundStyle(SenkoColor.ink)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(index == selected ? SenkoColor.raised : Color.clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("code.completion.word.\(index)")
                if index < words.count - 1 { Rectangle().fill(SenkoColor.line).frame(height: 1) }
            }
        }
        .frame(width: 260)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .shadow(color: SenkoColor.shadow, radius: SenkoElevation.popup, y: SenkoSpace.s4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: AppLocalized("Suggested words")))
        .accessibilityIdentifier("code.completion.words")
    }
}

/// The active file's outline (`SE_OUTLINE`, from its grammar on this device; asked when the sheet opens, never per
/// keystroke): its definitions, nested; a tap moves the caret to one. Names are the file's text, shown plain.
/// Android twin: code/ui/CodeOutlineSheet.kt.
struct CodeOutlineSheet: View {
    let model: CodeWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var outline: CodeOutline?
    @State private var failed = false
    /// The tab and revision the outline was read at: a row moves the caret only while the file is still there.
    @State private var readAt: (tab: CodeTab.ID, revision: UInt64)?

    var body: some View {
        NavigationStack {
            Group {
                if let outline {
                    if !outline.available || outline.symbols.isEmpty {
                        SenkoEmptyState(title: "No outline", message: "This file has no definitions Senko can list.",
                                        symbol: "list.bullet.indent") { EmptyView() }
                            .accessibilityIdentifier("code.outline.empty")
                    } else {
                        list(outline)
                    }
                } else if failed {
                    SenkoEmptyState(title: "No outline", message: "The outline couldn’t be read. Try again.",
                                    symbol: "list.bullet.indent") { EmptyView() }
                        .accessibilityIdentifier("code.outline.failed")
                } else {
                    SenkoSpinner().frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityIdentifier("code.outline.loading")
                }
            }
            .background(SenkoColor.paper)
            .senkoNavigationTitle(Text("Outline"))
            .senkoSheetClose(accessibilityID: "code.outline.close") { dismiss() }
        }
        .tint(SenkoColor.ember)
        .task { await load() }
    }

    private func list(_ outline: CodeOutline) -> some View {
        List {
            ForEach(Array(CodeOutlineSymbol.flatten(outline.symbols).enumerated()), id: \.offset) { index, entry in
                Button {
                    if let readAt, let now = model.active, now.id == readAt.tab, now.revision == readAt.revision {
                        model.jump(to: entry.symbol.selectionRange.start.pos)
                    }
                    dismiss()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: Self.symbol(entry.symbol.kind)).foregroundStyle(SenkoColor.secondary).frame(width: 20)
                        Text(verbatim: CodeVisibleText.plain(entry.symbol.name))
                            .senkoMono(.headline, plain: true).foregroundStyle(SenkoColor.ink).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(verbatim: "\(entry.symbol.selectionRange.start.line + 1)")
                            .senkoMono(.footnote).foregroundStyle(SenkoColor.secondary)
                    }
                    .padding(.leading, CGFloat(min(entry.depth, 8)) * 16)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(SenkoColor.paper)
                .accessibilityIdentifier("code.outline.row.\(index)")
            }
            if outline.truncated {
                Text(verbatim: AppLocalized("Only part of the outline is shown."))
                    .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    .listRowBackground(SenkoColor.paper)
                    .accessibilityIdentifier("code.outline.truncated")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .accessibilityIdentifier("code.outline.rows")
    }

    private func load() async {
        guard outline == nil, let language = model.language, let tab = model.active, tab.buffer != 0 else { failed = true; return }
        if let read = await language.outline(buffer: tab.buffer, revision: tab.revision) {
            outline = read
            readAt = (tab.id, tab.revision)
        } else {
            failed = true
        }
    }

    /// The icon for an LSP SymbolKind (2 module, 5 class or type, 6 method, 7 property, 11 interface, 12 function, 14
    /// constant, anything else a plain symbol).
    static func symbol(_ kind: Int) -> String {
        switch kind {
        case 2: "shippingbox"
        case 5: "c.square"
        case 6, 12: "f.cursive"
        case 7: "p.square"
        case 11: "i.square"
        case 14: "number"
        default: "chevron.left.forwardslash.chevron.right"
        }
    }
}

extension CodeWorkspaceModel {
    /// Moves the caret to `pos` in the active tab and brings it into view (an outline row's tap).
    func jump(to pos: CodePos) {
        guard let index = activeIndex else { return }
        tabSet[index].selections = [CodeSel(caret: pos)]
        tabSet[index].scrollLine = pos.line > 3 ? pos.line - 3 : 0
        if let view {
            view.selections = [CodeSel(caret: pos)]
            view.scroll(toLine: tabSet[index].scrollLine)
        }
        showCode()
    }
}
