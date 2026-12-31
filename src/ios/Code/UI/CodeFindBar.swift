import SwiftUI
import UIKit

// MARK: The bar

/// The find bar over the editor: the query with its count in a `SenkoSearchField`, ↑ ↓ ✕; the replace row (Replace,
/// All); and the options as `SenkoChip` toggles with labels.
struct CodeFindBar: View {
    let find: CodeFindModel
    let commands: CodeCommands
    @State private var queryFocused = false
    @State private var replaceFocused = false

    var body: some View {
        @Bindable var find = find
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                SenkoSearchField(focused: queryFocused) {
                    CodeSearchField(placeholder: AppLocalized("Find"), text: $find.query, accessibilityID: "code.find.query",
                                    commands: commands, focusRequest: find.focusRequest,
                                    onReturn: { shift in shift ? find.previous() : find.next() }, onEscape: { find.close() },
                                    onFocus: { queryFocused = $0 })
                    Text(verbatim: find.countText).senkoType(.footnote)
                        .foregroundStyle(SenkoColor.secondary).monospacedDigit().lineLimit(1).fixedSize()
                        .accessibilityIdentifier("code.find.count")
                }
                circle("chevron.up", "Previous match", "code.find.previous") { find.previous() }.disabled(find.matches.isEmpty)
                circle("chevron.down", "Next match", "code.find.next") { find.next() }.disabled(find.matches.isEmpty)
                circle("xmark", "Close find", "code.find.close") { find.close() }
            }
            if find.showsReplace {
                HStack(spacing: 6) {
                    SenkoSearchField(focused: replaceFocused) {
                        CodeSearchField(placeholder: AppLocalized("Replace with"), text: $find.replacement,
                                        accessibilityID: "code.find.replace", commands: commands,
                                        onReturn: { _ in Task { await find.replaceOne() } }, onEscape: { find.close() },
                                        onFocus: { replaceFocused = $0 })
                    }
                    // Only the two buttons wait for a match: the field takes the replacement at any time.
                    Button { Task { await find.replaceOne() } } label: { Label("Replace", systemImage: "arrow.2.squarepath") }
                        .accessibilityIdentifier("code.find.replaceOne")
                        .disabled(!find.canReplace)
                    Button { Task { await find.replaceAll() } } label: { Label("All", systemImage: "text.badge.checkmark") }
                        .accessibilityLabel(Text("Replace all"))
                        .accessibilityIdentifier("code.find.replaceAll")
                        .disabled(!find.canReplace)
                }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false, bodyLabel: true))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    SenkoChip("Match case", systemImage: "textformat", isSelected: find.caseSensitive) { find.caseSensitive.toggle() }.emberSelected()
                        .accessibilityIdentifier("code.find.case")
                    SenkoChip("Whole word", image: "code.wholeWord", isSelected: find.wholeWord) { find.wholeWord.toggle() }.emberSelected()
                        .accessibilityIdentifier("code.find.word")
                    SenkoChip("Regex", image: "code.regex", isSelected: find.regex) { find.regex.toggle() }.emberSelected()
                        .accessibilityIdentifier("code.find.regex")
                    if !find.showsReplace {
                        SenkoChip("Replace", systemImage: "arrow.2.squarepath", isSelected: find.showsReplace) { find.showsReplace.toggle() }.emberSelected()
                            .accessibilityIdentifier("code.find.showReplace")
                    }
                }
            }
            if let error = find.error {
                Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .senkoType(.footnote).foregroundStyle(SenkoColor.error)
                    .accessibilityIdentifier("code.find.error")
            }
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 8))
        .background(SenkoColor.paper)
        .overlay(alignment: .bottom) { Rectangle().fill(SenkoColor.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.find")
        .onChange(of: find.showsReplace) { Task { await find.refresh() } }
    }

    private func circle(_ symbol: String, _ label: LocalizedStringKey, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { SenkoCircleLabel(symbol: symbol) }
            .buttonStyle(.senkoCircle)
            .accessibilityLabel(Text(label)).accessibilityIdentifier(id)
    }
}

