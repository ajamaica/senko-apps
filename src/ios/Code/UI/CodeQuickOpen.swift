import SwiftUI

/// Go to file: a field and the files whose path holds its letters in order (`SE_FIND_FILES`, best first), the matched
/// letters in ember. An empty field lists recently opened files first. 100 ms after the last keystroke it asks again
/// off the main actor, and only the newest answer is shown. Choosing a row (or Return for the first) opens it in a preview tab. Android twin:
/// code/ui/CodeQuickOpen.kt.
struct CodeQuickOpen: View {
    let model: CodeWorkspaceModel
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [CodeFileHit] = []
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                field.padding(.horizontal, 16).padding(.vertical, 10)
                List(results, id: \.path) { hit in
                    Button { choose(hit.path) } label: { row(hit) }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .listRowBackground(SenkoColor.paper)
                        .accessibilityIdentifier("code.quickOpen.result")
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .accessibilityIdentifier("code.quickOpen.results")
            }
            .background(SenkoColor.paper)
            .codeSheetTitle(Text("Go to file"))
            .navigationBarTitleDisplayMode(.inline)
            .senkoSheetClose(accessibilityID: "code.quickOpen.close") { dismiss() }
        }
        .tint(SenkoColor.ember)
        .task(id: query) {
            // A short pause after each keystroke; a newer keystroke cancels this one.
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            if let found = await model.quickOpen(query) { results = found }
        }
        .onAppear { focused = true }
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("File name", text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.go)
                .focused($focused)
                .onSubmit { if let first = results.first { choose(first.path) } }
                .accessibilityIdentifier("code.quickOpen.field")
            Image(systemName: "magnifyingglass").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
        }
        .senkoType(.headline, plain: true)
        .padding(.horizontal, 14).frame(minHeight: 48)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(focused ? SenkoColor.ember : SenkoColor.line, lineWidth: SenkoBorder.regular))
    }

    private func row(_ hit: CodeFileHit) -> some View {
        let name = (hit.path as NSString).lastPathComponent
        let folder = (hit.path as NSString).deletingLastPathComponent
        let nameStart = hit.path.utf16.count - name.utf16.count
        let marked = Set(hit.hits.map(Int.init))
        return HStack(spacing: 12) {
            Image(systemName: SuiteFileIcon.outline(fileName: name, directory: false))
                .senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.secondary).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.highlighted(name, from: nameStart, marked: marked))
                    .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                    .lineLimit(1).truncationMode(.middle)
                if !folder.isEmpty {
                    Text(Self.highlighted(folder, from: 0, marked: marked))
                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        .lineLimit(1).truncationMode(.head)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(Text(verbatim: folder))
    }

    /// `text` with the characters whose UTF-16 offsets (counted from `from` in the whole path) are in `marked` drawn in
    /// ember and underlined.
    static func highlighted(_ text: String, from start: Int, marked: Set<Int>) -> AttributedString {
        var out = AttributedString()
        var offset = start
        for character in text {
            let units = character.utf16.count
            var piece = AttributedString(String(character))
            if (offset..<offset + units).contains(where: marked.contains) {
                piece.foregroundColor = SenkoColor.ember
                piece.underlineStyle = .single
            }
            out += piece
            offset += units
        }
        return out
    }
}
