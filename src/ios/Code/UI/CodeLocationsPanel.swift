import SwiftUI

/// Several definitions, or references: grouped by file (project files first, files outside the project after, with a
/// lock), a preview line each (the engine's, plain, hidden characters shown), the cap line when the server sent more than
/// 2,000, and a quiet count of locations Code doesn't follow. A row opens its place (a project file in a tab with the range
/// selected; a file outside the project in the read-only peek, by the person's tap). A sheet, ✕ in Duo's side rail.
/// `code.locations`. Android twin: code/ui/CodeLocationsPanel.kt.
struct CodeLocationsSheet: View {
    let model: CodeWorkspaceModel
    let shown: CodeLocationsShown
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CodeLocationsPanel(shown: shown) { location in
                dismiss()
                Task { await model.navigate(to: location, client: shown.client) }
            }
            .senkoNavigationTitle(Text(verbatim: title))
            .senkoSheetClose(accessibilityID: "code.locations.close") { dismiss() }
        }
        .tint(SenkoColor.ember)
    }

    private var title: String {
        shown.kind == .definitions ? AppLocalized("Definitions") : AppLocalized("References")
    }
}

struct CodeLocationsPanel: View {
    let shown: CodeLocationsShown
    let open: (CodeLocation) -> Void

    var body: some View {
        let groups = shown.groups
        List {
            ForEach(Array(groups.enumerated()), id: \.element.id) { groupIndex, group in
                Section {
                    ForEach(group.rows, id: \.number) { row in
                        self.row(row.location, number: row.number)
                    }
                } header: {
                    header(group, index: groupIndex)
                }
            }
            if shown.answer.truncated {
                note(AppLocalized("Showing the first \(CodeLocationsAnswer.maxListed)."), symbol: "ellipsis.circle", id: "code.locations.truncated")
            }
            if shown.answer.dropped > 0 {
                note(AppLocalized("\(shown.answer.dropped) results Code doesn’t follow were left out."), symbol: "eye.slash",
                     id: "code.locations.dropped")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 44)
        .background(SenkoColor.paper)
        .accessibilityIdentifier("code.locations")
    }

    private func header(_ group: CodeLocationsShown.Group, index: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: group.path == nil ? "lock" : "doc.text").accessibilityHidden(true)
            Text(verbatim: CodeVisibleText.plain(group.name)).senkoMono(.footnote)
                .lineLimit(1).truncationMode(.middle).environment(\.layoutDirection, .leftToRight)
            if group.path == nil {
                Text("Outside the project").senkoType(.caption)
            }
            Spacer(minLength: 4)
            Text(verbatim: "\(group.rows.count)").senkoType(.caption).monospacedDigit()
        }
        .foregroundStyle(SenkoColor.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.locations.file.\(index)")
    }

    private func row(_ location: CodeLocation, number: Int) -> some View {
        Button { open(location) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: Self.symbol(location)).mirroredInRightToLeft().foregroundStyle(SenkoColor.secondary).frame(width: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if let preview = Self.preview(location) {
                        // style: exception (Markdown and code: a line of code at the location, in a fixed-width face)
                        Text(verbatim: preview).font(.system(.subheadline, design: .monospaced))
                            .foregroundStyle(SenkoColor.ink).lineLimit(2).environment(\.layoutDirection, .leftToRight)
                    }
                    Text(verbatim: Self.place(location)).senkoType(.caption)
                        .foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(SenkoColor.paper)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: [Self.preview(location), Self.place(location)].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityIdentifier("code.locations.row.\(number)")
    }

    private func note(_ text: String, symbol: String, id: String) -> some View {
        Label { Text(verbatim: text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: symbol) }
            .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            .listRowBackground(SenkoColor.paper)
            .accessibilityIdentifier(id)
    }

    static func symbol(_ location: CodeLocation) -> String {
        if case .external = location { return "lock" }
        return "arrow.turn.down.right" // direction: absolute (mirrored by mirroredInRightToLeft in row(_:number:))
    }

    /// The line the location starts on (the engine's, at most 200 characters), plain; none for a file outside the
    /// project (never previewed).
    static func preview(_ location: CodeLocation) -> String? {
        guard case .project(_, _, let preview?) = location, !preview.isEmpty else { return nil }
        return CodeServerText.shown(preview, bytes: 1_024)
    }

    /// "Ln 3, Col 5" (1-based).
    static func place(_ location: CodeLocation) -> String {
        let start = location.range.start
        return AppLocalized("Ln \(Int(start.line) + 1), Col \(Int(start.character) + 1)")
    }
}
