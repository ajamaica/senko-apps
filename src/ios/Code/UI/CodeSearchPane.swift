import SwiftUI

/// Project search (⌘⇧F, Search in the Files tab): the query and replacement fields, the options as icon toggles with
/// labels (Regex, Match case, Whole word, Files for the include and exclude globs), the summary ("4 results in 3 files",
/// or the notice for a capped search), and the results grouped by file with their counts, each match's line with the
/// match in ember. Tapping a match opens it. Preview replace opens `CodeReplacePreview`. A self-contained pane: the
/// phone shows it full screen in place of the workspace's tabs; Task 11 places it beside the editor on wide layouts.
/// Android twin: code/ui/CodeSearchPane.kt.
struct CodeSearchPane: View {
    let search: CodeSearchModel
    let commands: CodeCommands?
    /// A match was tapped.
    let open: (CodeSearchMatch) -> Void
    /// Escape in a field.
    let close: () -> Void
    @State private var collapsed: Set<String> = []
    @State private var focused: String?

    var body: some View {
        @Bindable var search = search
        VStack(spacing: 0) {
            // One scroll: the fields, options and summary scroll with the results, so a short screen with the keyboard up
            // still reaches every result (and scrolling puts the keyboard away).
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) { header }
                        .padding(.horizontal, 16).padding(.vertical, 8)
                    if let report = search.report { reportBanner(report) }
                    summary.padding(.horizontal, 16).padding(.vertical, 6)
                    results
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .accessibilityIdentifier("code.search.results")
            if !search.results.isEmpty {
                Button { search.openPreview() } label: { Label("Preview replace", systemImage: "arrow.2.squarepath") }
                    .buttonStyle(.senko(.primary))
                    .disabled(!search.canPreview(replacement: search.replacement))
                    .accessibilityIdentifier("code.search.previewReplace")
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    // A bar of its own under the results, so a result line never reads as cut by the button.
                    .background(SenkoColor.paper)
                    .overlay(alignment: .top) { Rectangle().fill(SenkoColor.line).frame(height: 1) }
            }
        }
        .background(SenkoColor.paper)
        .onChange(of: search.query.pattern) { search.changed() }
        .onChange(of: search.query.regex) { search.changed() }
        .onChange(of: search.query.caseSensitive) { search.changed() }
        .onChange(of: search.query.wholeWord) { search.changed() }
        .onChange(of: search.include) { search.changed() }
        .onChange(of: search.exclude) { search.changed() }
        .onChange(of: search.replacement) { search.replacementChanged() }
    }

    /// The query and replacement fields, the options, the globs and the error line.
    @ViewBuilder private var header: some View {
        @Bindable var search = search
        field(AppLocalized("Search in project"), $search.query.pattern, "code.search.query", symbol: "magnifyingglass",
              focusRequest: search.focusRequest)
        field(AppLocalized("Replace with"), $search.replacement, "code.search.replace", symbol: "arrow.2.squarepath")
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                SenkoChip("Regex", image: "code.regex", isSelected: search.query.regex) { search.query.regex.toggle() }.emberSelected()
                    .accessibilityIdentifier("code.search.regex")
                SenkoChip("Match case", systemImage: "textformat", isSelected: search.query.caseSensitive) { search.query.caseSensitive.toggle() }.emberSelected()
                    .accessibilityIdentifier("code.search.case")
                SenkoChip("Whole word", image: "code.wholeWord", isSelected: search.query.wholeWord) { search.query.wholeWord.toggle() }.emberSelected()
                    .accessibilityIdentifier("code.search.word")
                SenkoChip("Files", systemImage: "line.3.horizontal.decrease.circle", isSelected: search.showsGlobs) { search.showsGlobs.toggle() }.emberSelected()
                    .accessibilityIdentifier("code.search.globs")
            }
        }
        // The chips scroll out to the pane's edges (not cut at the fields' margin), starting in line with the fields.
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .padding(.horizontal, -16)
        if search.showsGlobs {
            field(AppLocalized("Files to include, like *.swift, src/"), $search.include, "code.search.include")
            field(AppLocalized("Files to exclude"), $search.exclude, "code.search.exclude")
        }
        if let error = search.error {
            Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle") }
                .senkoType(.footnote).foregroundStyle(SenkoColor.error)
                .accessibilityIdentifier("code.search.error")
        }
    }

    private func field(_ placeholder: String, _ text: Binding<String>, _ id: String, symbol: String? = nil,
                       focusRequest: Int = 0) -> some View {
        SenkoSearchField(focused: focused == id, systemImage: symbol) {
            CodeSearchField(placeholder: placeholder, text: text, accessibilityID: id, commands: commands, focusRequest: focusRequest,
                            onReturn: { _ in search.run() }, onEscape: close,
                            onFocus: { if $0 { focused = id } else if focused == id { focused = nil } }, dismissOnReturn: true)
        }
    }

    @ViewBuilder private var summary: some View {
        HStack(spacing: 8) {
            if search.running { SenkoSpinner(.small) }
            if !search.results.isEmpty || search.truncated {
                Text(verbatim: search.summary)
                    .accessibilityIdentifier("code.search.summary")
            } else if !search.running, !search.query.pattern.isEmpty, search.error == nil {
                Text("No results").accessibilityIdentifier("code.search.empty")
            }
            Spacer(minLength: 0)
        }
        .senkoType(.body, emphasis: true)
        .foregroundStyle(search.truncated ? SenkoColor.ember : SenkoColor.secondary)
        if let note = search.skippedNote {
            // Quiet: files reached through a link are never read.
            Text(verbatim: note)
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("code.search.skipped")
        }
    }

    @ViewBuilder private var results: some View {
        ForEach(search.results) { file in
            Button { toggle(file.path) } label: { fileRow(file) }
                .buttonStyle(.plain)
                .padding(.leading, 12).padding(.trailing, 16)
                .accessibilityIdentifier("code.search.file.\(file.path)")
            if !collapsed.contains(file.path) {
                ForEach(Array(file.matches.enumerated()), id: \.offset) { _, match in
                    Button { open(match) } label: { matchRow(match) }
                        .buttonStyle(.plain)
                        .padding(.leading, 36).padding(.trailing, 16)
                        .accessibilityIdentifier("code.search.match")
                }
            }
        }
    }

    private func toggle(_ path: String) {
        if collapsed.contains(path) { collapsed.remove(path) } else { collapsed.insert(path) }
    }

    private func fileRow(_ file: CodeFileMatches) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small, weight: .semibold)
                .rotationEffect(.degrees(collapsed.contains(file.path) ? -90 : 0))
                .foregroundStyle(SenkoColor.secondary)
            Image(systemName: SuiteFileIcon.outline(fileName: file.name, directory: false))
                .senkoIcon(SenkoIconSize.inline).foregroundStyle(SenkoColor.secondary)
            Text(verbatim: file.name).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                .lineLimit(1)
            Text(verbatim: file.folder).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                .lineLimit(1).truncationMode(.head)
            Spacer(minLength: 4)
            Text(verbatim: "\(file.matches.count)").senkoType(.caption, emphasis: true)
                .foregroundStyle(SenkoColor.secondary).monospacedDigit()
                .padding(.horizontal, 8).frame(minWidth: 26, minHeight: 22)
                .background(SenkoColor.raised, in: Capsule())
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: file.name))
        .accessibilityValue(Text(verbatim: AppLocalized("\(AppLocalized("\(file.matches.count) results")) in \(file.folder)")))
        .accessibilityAddTraits(collapsed.contains(file.path) ? [] : [.isSelected])
    }

    private func matchRow(_ match: CodeSearchMatch) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(match.line + 1)").senkoMono(.micro).foregroundStyle(SenkoColor.secondary)
                .frame(minWidth: 26, alignment: .trailing)
            Text(Self.snippet(match.preview, ranges: [NSRange(location: Int(match.start), length: Int(match.end - match.start))],
                              mark: .find))
                // style: exception (Markdown and code: the matching line of code, in a fixed-width face)
                .font(.system(.footnote, design: .monospaced)).foregroundStyle(SenkoColor.ink)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        // A line of code reads left to right, number first, in a right-to-left interface too.
        .environment(\.layoutDirection, .leftToRight)
        .contentShape(Rectangle())
    }

    // MARK: Report

    private func reportBanner(_ report: CodeReplaceReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SenkoBanner(text: Text(verbatim: AppLocalized("Replaced in \(report.replaced.count) files")), symbol: "checkmark") { EmptyView() }
            ForEach(CodeSkipReason.allCases, id: \.self) { reason in
                let paths = report.skipped(reason)
                if !paths.isEmpty {
                    SenkoBanner(text: Text(verbatim: Self.skippedSentence(reason, paths: paths)), symbol: "exclamationmark.triangle") { EmptyView() }
                        .accessibilityIdentifier("code.replace.skipped.\(reason.rawValue)")
                }
            }
        }
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.replace.report")
    }

    /// The report's line for the files skipped for `reason`: how many, why, and their names.
    static func skippedSentence(_ reason: CodeSkipReason, paths: [String]) -> String {
        let names = paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        let files = AppLocalized("\(paths.count) code files")
        switch reason {
        case .changed: return AppLocalized("Skipped \(files) changed since the preview: \(names)")
        case .readOnly: return AppLocalized("Skipped \(files) that can’t be edited: \(names)")
        case .gone: return AppLocalized("Skipped \(files) deleted since the preview: \(names)")
        case .failed: return AppLocalized("Skipped \(files) Code couldn’t change: \(names)")
        }
    }

    // MARK: Lines

    enum Mark { case find, removed, added }

    /// `line` with `ranges` (UTF-16) marked: a find match in an ember wash, a preview's removed and added text in bold
    /// and underlined. A long line starts a little before its first mark, so the mark is on screen.
    static func snippet(_ line: String, ranges: [NSRange], mark: Mark) -> AttributedString {
        let ns = line as NSString
        var start = 0
        if let first = ranges.first, first.location > 40 {
            start = ns.rangeOfComposedCharacterSequence(at: first.location - 24).location
        }
        var out = AttributedString(start > 0 ? "…" : "")
        var at = start
        for range in ranges where range.location >= at && range.location + range.length <= ns.length {
            out += AttributedString(ns.substring(with: NSRange(location: at, length: range.location - at)))
            var piece = AttributedString(ns.substring(with: range))
            switch mark {
            case .find:
                piece.backgroundColor = SenkoColor.ember.opacity(0.18)
                piece.foregroundColor = SenkoColor.ember
            case .removed, .added:
                piece.inlinePresentationIntent = .stronglyEmphasized
                piece.underlineStyle = .single
            }
            out += piece
            at = range.location + range.length
        }
        if at < ns.length { out += AttributedString(ns.substring(from: at)) }
        return out
    }
}
