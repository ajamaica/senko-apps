import SwiftUI

/// The editor's bar (`SenkoStageBar`): the open tabs, then Go to file at its trailing end, with or without a tab open. A
/// tab has its file icon and name (italic while a preview), a dot when edited, and ✕ on the active one. Tap shows a tab,
/// tapping it twice pins it. Reduce Motion: the strip jumps to the active tab. Android twin: code/ui/CodeTabStrip.kt.
struct CodeTabStrip: View {
    let model: CodeWorkspaceModel
    let goToFile: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SenkoStageBar(line: .bottom) {
            if model.tabs.isEmpty, model.peek == nil { Spacer(minLength: SenkoSpace.s0) } else { tabs }
            SenkoIconButton("doc.text.magnifyingglass", label: "Go to file", action: goToFile)
                .disabled(model.session == nil)
                .accessibilityIdentifier("code.workspace.quickOpen")
                .padding(.horizontal, SenkoSpace.s4)
        }
    }

    private var tabs: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    let tabs = model.tabs
                    ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                        item(tab).id(tab.id)
                        // A hairline between two unselected tabs only: none beside the selected tab's fill or after the last.
                        let next = index + 1 < tabs.count
                        if (next || model.peek != nil), !isSelected(tab),
                           !(next ? isSelected(tabs[index + 1]) : model.peekShown) {
                            Rectangle().fill(SenkoColor.line).frame(width: 1).padding(.vertical, 12)
                        }
                    }
                    if let peek = model.peek { peekItem(peek).id(peek.id) }
                }
            }
            .onChange(of: model.activeTab) { _, id in
                if let id { withAnimation(reduceMotion ? nil : .default) { reader.scrollTo(id) } }
            }
            .onChange(of: model.peekShown) { _, shown in
                if shown, let id = model.peek?.id { withAnimation(reduceMotion ? nil : .default) { reader.scrollTo(id) } }
            }
        }
        // The bar's own height less its rule, so the selected tab's ember underline sits on the rule.
        .frame(height: StudioShellMetrics.stageBar - SenkoBorder.regular)
        .padding(.bottom, SenkoBorder.regular)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.tabs")
        // In right-to-left the tabs start beside Duo's side rail: a line's width of room keeps them off it, as the Files list.
        .padding(.horizontal, SenkoBorder.regular)
    }

    /// The peek of a file outside the project: a lock, its file name, ✕ while shown. Not a project tab (never saved,
    /// never restored).
    private func peekItem(_ peek: CodePeekTab) -> some View {
        let selected = model.peekShown
        return HStack(spacing: 0) {
            Button { model.showPeek() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                    Text(verbatim: CodeVisibleText.plain(peek.name)).lineLimit(1)
                }
                .senkoType(.body, emphasis: selected)
                .foregroundStyle(selected ? SenkoColor.ink : SenkoColor.secondary)
                .padding(.leading, 14).padding(.trailing, selected ? 2 : 14)
                .frame(minHeight: 44).frame(maxWidth: 220)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: CodeVisibleText.plain(peek.name)))
            .accessibilityValue(Text("Read-only, outside this project"))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("code.peek.tab")
            Button { model.closePeek() } label: {
                Image(systemName: "xmark").senkoIcon(SenkoIconSize.small, weight: .medium)
                    .foregroundStyle(SenkoColor.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Close \(CodeVisibleText.plain(peek.name))"))
            .accessibilityIdentifier("code.peek.close")
        }
        .frame(maxHeight: .infinity)
        .background(selected ? SenkoColor.raised : .clear, ignoresSafeAreaEdges: [])  // never up into the band above the bar (Duo)
        .overlay(alignment: .bottom) { if selected { Rectangle().fill(SenkoColor.ember).frame(height: 2) } }
    }

    private func isSelected(_ tab: CodeTab) -> Bool { model.activeTab == tab.id && !model.peekShown }

    private func item(_ tab: CodeTab) -> some View {
        let selected = isSelected(tab)
        return HStack(spacing: 0) {
            Button { model.activate(tab.id) } label: {
                HStack(spacing: 6) {
                    Image(systemName: SuiteFileIcon.outline(fileName: tab.name, directory: false))
                        .senkoIcon(SenkoIconSize.inline).accessibilityHidden(true)
                    Text(verbatim: tab.name).italic(tab.preview).lineLimit(1)
                    if tab.dirty {
                        Circle().fill(SenkoColor.ember).frame(width: 7, height: 7).accessibilityHidden(true)
                    }
                }
                .senkoType(.body, emphasis: selected)
                .foregroundStyle(selected ? SenkoColor.ink : SenkoColor.secondary)
                .padding(.leading, 14).padding(.trailing, selected ? 2 : 14)
                .frame(minHeight: 44).frame(maxWidth: 220)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count: 2).onEnded { model.pin(tab.id) })
            .accessibilityLabel(Text(verbatim: tab.name))
            // VoiceOver: the file's name, then "Unsaved" while it has edits not on disk yet.
            .accessibilityValue(tab.dirty ? Text("Unsaved") : Text(verbatim: ""))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("code.tabs.tab.\(tab.path)")
            if selected {
                Button { Task { _ = await model.closeTab(tab.id) } } label: {
                    Image(systemName: "xmark").senkoIcon(SenkoIconSize.small, weight: .medium)
                        .foregroundStyle(SenkoColor.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Close \(tab.name)"))
                .accessibilityIdentifier("code.tabs.close")
            }
        }
        .frame(maxHeight: .infinity)
        .background(selected ? SenkoColor.raised : .clear, ignoresSafeAreaEdges: [])  // never up into the band above the bar (Duo)
        .overlay(alignment: .bottom) { if selected { Rectangle().fill(SenkoColor.ember).frame(height: 2) } }
    }
}
