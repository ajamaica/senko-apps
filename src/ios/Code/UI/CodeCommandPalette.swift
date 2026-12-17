import SwiftUI

/// ⇧⌘P: every `CodeCommandID` with its icon, its title and its shortcut, filtered as you type (`CodePaletteFilter`, the
/// quick-open scorer's rules, best first, matched letters in ember). A command that can't run now (a later phase, a
/// read-only tab) is listed, disabled. Choosing a row (or Return for the first that runs) closes the palette and runs it
/// (`CodeCommands.choose`). Android twin: code/ui/CodeCommandPalette.kt.
struct CodeCommandPalette: View {
    let commands: CodeCommands
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var focused: Bool

    private var rows: [CodeCommandID] { CodePaletteFilter.filter(query, CodeCommandID.allCases) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                field.padding(.horizontal, 16).padding(.vertical, 10)
                if rows.isEmpty {
                    SenkoEmptyState(title: "No commands match", message: "Try fewer letters.", symbol: "command") { EmptyView() }
                        .accessibilityIdentifier("code.palette.empty")
                } else {
                    List(rows, id: \.self) { id in
                        Button { commands.choose(id) } label: { row(id) }
                            .buttonStyle(.plain)
                            .disabled(!commands.canRun(id))
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                            .listRowBackground(SenkoColor.paper)
                            .accessibilityIdentifier("code.palette.row.\(id.rawValue)")
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .accessibilityIdentifier("code.palette.rows")
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .background(SenkoColor.paper)
            .senkoNavigationTitle(Text("Command palette"))
            .senkoSheetClose(accessibilityID: "code.palette.close") { dismiss() }
        }
        .tint(SenkoColor.ember)
        .onAppear { focused = true }
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("Command name", text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go)
                .focused($focused)
                .onSubmit { if let first = rows.first(where: commands.canRun) { commands.choose(first) } }
                .accessibilityIdentifier("code.palette.field")
            Image(systemName: "magnifyingglass").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
        }
        .senkoType(.headline, plain: true)
        .padding(.horizontal, 14).frame(minHeight: 48)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(focused ? SenkoColor.ember : SenkoColor.line, lineWidth: SenkoBorder.regular))
    }

    private func row(_ id: CodeCommandID) -> some View {
        let title = CodeShortcuts.title(id)
        let hits = Set(CodePaletteFilter.score(query, title)?.hits ?? [])
        let shortcut = CodeShortcuts.listed(id).map(CodeShortcuts.label)
        let enabled = commands.canRun(id)
        return HStack(spacing: 12) {
            Self.icon(id).foregroundStyle(id == .askSenko ? SenkoColor.ember : SenkoColor.secondary)
                .frame(width: 24, height: 24).accessibilityHidden(true)
            Text(CodeQuickOpen.highlighted(title, from: 0, marked: hits))
                .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let shortcut {
                Text(verbatim: shortcut).senkoMono(.footnote).foregroundStyle(SenkoColor.secondary)
                    .accessibilityHidden(true)
            }
        }
        .opacity(enabled ? 1 : 0.45)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(shortcut.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
    }

    /// The row's glyph: the bar key's for the bar's own commands, the Senko mark for Ask Senko, else an SF Symbol.
    @ViewBuilder
    static func icon(_ id: CodeCommandID) -> some View {
        if id == .askSenko {
            SenkoMark.image(size: .control)
        } else if let key = CodeKeyboardBarLayout.all.first(where: { $0.command == id && $0.id != "tab" }), key.ios.hasPrefix("code.") {
            Image(key.ios).renderingMode(.template).resizable().scaledToFit().frame(width: 20, height: 20)
        } else {
            Image(systemName: symbol(id)).senkoIcon(SenkoIconSize.control).mirroredInRightToLeft(id == .goToDefinition)
        }
    }

    static func symbol(_ id: CodeCommandID) -> String {
        switch id {
        case .quickOpen: "doc.text.magnifyingglass"
        case .commandPalette: "command"
        case .projectSearch: "magnifyingglass"
        case .find: "text.magnifyingglass"
        case .replace: "arrow.2.squarepath"
        case .toggleComment: "text.quote"
        case .moveLineUp: "arrow.up.square"
        case .moveLineDown: "arrow.down.square"
        case .duplicateLine: "plus.square.on.square"
        case .selectNextMatch: "text.cursor"
        case .indent: "increase.indent"
        case .outdent: "decrease.indent"
        case .save: "square.and.arrow.down"
        case .closeTab: "xmark"
        case .nextTab: "arrow.forward.square"
        case .previousTab: "arrow.backward.square"
        case .undo: "arrow.uturn.backward"
        case .redo: "arrow.uturn.forward"
        case .goToDefinition: "arrow.turn.down.right" // direction: absolute (mirrored by mirroredInRightToLeft in icon(_:))
        case .codeActions: "lightbulb"
        case .outline: "list.bullet.indent"
        case .languageServer: "server.rack"
        case .hover: "info.circle"
        case .problems: "exclamationmark.triangle"
        case .findReferences: "list.bullet.rectangle"
        case .navigateBack: "chevron.backward"
        case .navigateForward: "chevron.forward"
        case .rename: "pencil"
        case .formatDocument: "text.alignleft"
        case .organizeImports: "arrow.up.arrow.down"
        case .caretLeft: "arrow.left" // direction: absolute (physical arrow key; code stays left-to-right)
        case .caretRight: "arrow.right" // direction: absolute (physical arrow key; code stays left-to-right)
        case .caretUp: "arrow.up"
        case .caretDown: "arrow.down"
        case .tab: "arrow.right.to.line" // direction: absolute (Tab key glyph; indents code, which stays left-to-right)
        case .askSenko, .braceOpen, .braceClose, .parenOpen, .parenClose, .bracketOpen, .bracketClose, .quote, .semicolon:
            "chevron.left.forwardslash.chevron.right"
        }
    }
}
