import SwiftUI

/// The replace preview: each file's lines before and after, each file with its own checkbox, then Cancel or Replace in
/// N files. Replace re-checks every checked file against the stamp it had when the results were read and changes only
/// those still the same (`CodeSearchModel.apply`); the search pane then lists what was skipped. A self-contained view
/// for the phone's Search screen and Task 11's middle column. Android twin: code/ui/CodeReplacePreview.kt.
struct CodeReplacePreview: View {
    let search: CodeSearchModel
    let plan: CodeReplacePlan
    @Environment(\.dynamicTypeSize) private var typeSize

    private var files: [CodeFileMatches] { search.results.filter { plan.files[$0.path] != nil } }
    private var checked: [CodeFileMatches] { files.filter { !search.excluded.contains($0.path) } }

    var body: some View {
        VStack(spacing: 0) {
            Text(summary)
                .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .accessibilityIdentifier("code.replace.summary")
            if plan.truncated {
                SenkoBanner(text: Text("Showing the first 10,000 matches. Narrow the search to replace."),
                             symbol: "exclamationmark.triangle") { EmptyView() }
                    .accessibilityIdentifier("code.replace.truncated")
            }
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(files) { file in section(file) }
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
            }
            .accessibilityIdentifier("code.replace.preview")
            // Side by side; stacked at accessibility sizes, where two long labels ("In 3 Dateien ersetzen") can't share a row.
            (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))) {
                Button { search.cancelPreview() } label: { Label("Cancel", systemImage: "xmark").frame(maxWidth: .infinity) }
                    .buttonStyle(.senko(.secondary))
                    .disabled(search.applying)
                    .accessibilityIdentifier("code.replace.cancel")
                // Its own task: leaving this screen doesn't cut the replace short, and nothing closes the preview until it
                // reports (`CodeSearchModel.applying`).
                Button {
                    Task { await search.applyPreview() }
                } label: {
                    Label { Text(verbatim: AppLocalized("Replace in \(checked.count) files")) } icon: { Image(systemName: "arrow.2.squarepath") }
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.primary))
                .disabled(checked.isEmpty || search.applying || plan.truncated)
                .accessibilityIdentifier("code.replace.apply")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .overlay(alignment: .top) { Rectangle().fill(SenkoColor.line).frame(height: 1) }
        }
        .background(SenkoColor.paper)
    }

    private var summary: AttributedString {
        var query = AttributedString(plan.query.pattern)
        query.font = Font(SenkoType.body.uiFont(emphasis: true, monospaced: true))
        var replacement = AttributedString(plan.replacement)
        replacement.font = Font(SenkoType.body.uiFont(emphasis: true, monospaced: true))
        let count = checked.reduce(0) { $0 + $1.matches.count }
        let total = files.reduce(0) { $0 + $1.matches.count }
        var out = AttributedString(AppLocalized("Replace \(plan.query.pattern) with \(plan.replacement)"))
        // The query and the replacement in code type, wherever the translation puts them.
        if let range = out.range(of: plan.query.pattern) { out.replaceSubrange(range, with: query) }
        if !plan.replacement.isEmpty, let range = out.range(of: plan.replacement, options: .backwards) {
            out.replaceSubrange(range, with: replacement)
        }
        out += AttributedString(" · " + AppLocalized("\(count) of \(total) in \(AppLocalized("\(checked.count) code files"))"))
        return out
    }

    private func section(_ file: CodeFileMatches) -> some View {
        let included = !search.excluded.contains(file.path)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if included { search.excluded.insert(file.path) } else { search.excluded.remove(file.path) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: included ? "checkmark.square.fill" : "square")
                        .senkoIcon(SenkoIconSize.large).foregroundStyle(included ? SenkoColor.ember : SenkoColor.secondary)
                    Text(verbatim: file.name).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                    Text(verbatim: file.folder).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                        .lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Include \(file.name)"))
            .accessibilityAddTraits(included ? [.isSelected] : [])
            .accessibilityIdentifier("code.replace.include.\(file.path)")
            Rectangle().fill(SenkoColor.line).frame(height: 1)
            ForEach(search.previewLines(for: file.path, replacement: plan.replacement), id: \.line) { line in
                diffRow(line.line, sign: "−", text: CodeSearchPane.snippet(line.before, ranges: line.beforeRanges, mark: .removed),
                        tint: SenkoColor.error.opacity(0.07))
                diffRow(line.line, sign: "+", text: CodeSearchPane.snippet(line.after, ranges: line.afterRanges, mark: .added),
                        tint: SenkoColor.sage.opacity(0.55))
            }
        }
        .opacity(included ? 1 : 0.55)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
    }

    private func diffRow(_ line: UInt32, sign: String, text: AttributedString, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "\(line + 1)").frame(minWidth: 26, alignment: .trailing).foregroundStyle(SenkoColor.secondary)
            Text(verbatim: sign).foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
            Text(text).foregroundStyle(SenkoColor.ink).lineLimit(1)
            Spacer(minLength: 0)
        }
        // style: exception (Markdown and code: a line of code with its replacement, in a fixed-width face)
        .font(.system(.footnote, design: .monospaced))
        .padding(.horizontal, 12).padding(.vertical, 6)
        // A line of code reads left to right, number first, in a right-to-left interface too.
        .environment(\.layoutDirection, .leftToRight)
        .background(tint)
    }
}
