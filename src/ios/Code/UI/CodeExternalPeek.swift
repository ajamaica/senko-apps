import SwiftUI
import UIKit

/// A file outside the project, shown in its own tab (`CodePeekTab`): a lock, its file name, a plain line saying what it is,
/// and its text in the editor's read-only mode — plain text with no highlighting, every hidden, bidi or control character
/// drawn as a visible escape, the location's range selected. The text view is not the workspace's editor: it runs no
/// command, has no keyboard bar, no Ask Senko and no link, and typing in it changes nothing. Nothing of it is saved,
/// added to the project, searchable by Senko's tools or put in any context sent to Senko; it goes when its tab closes.
/// `code.peek`. Android twin: code/ui/CodeExternalPeek.kt.
struct CodePeekView: View {
    let model: CodeWorkspaceModel
    let peek: CodePeekTab

    var body: some View {
        VStack(spacing: 0) {
            header
            switch peek.state {
            case .loading:
                VStack(spacing: 10) {
                    SenkoSpinner()
                    Text(verbatim: AppLocalized("Reading \(CodeVisibleText.plain(peek.name)) from the build machine…"))
                        .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("code.peek.loading")
            case .failed(let message):
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "lock").senkoIcon(SenkoIconSize.display).foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                    Text("Can’t show this file").senkoType(.title)
                        .foregroundStyle(SenkoColor.ink).accessibilityAddTraits(.isHeader)
                    Text(verbatim: message).senkoType(.body).foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("code.peek.failed")
            case .ready(let lines, let selection):
                CodePeekTextHost(peek: peek.id, lines: lines, selection: selection)
                    .accessibilityIdentifier("code.peek.text")
            }
        }
        .background(SenkoColor.paper)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.peek")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.fill").foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: CodeVisibleText.plain(peek.name)).senkoMono(.body, emphasis: true)
                    .foregroundStyle(SenkoColor.ink).lineLimit(1).truncationMode(.middle)
                    .environment(\.layoutDirection, .leftToRight)
                Text("Read-only, outside this project. Shown as plain text from the build machine; never saved, and Senko doesn’t see it.")
                    .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.raised)
        .overlay(alignment: .bottom) { Rectangle().fill(SenkoColor.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.peek.header")
    }
}

/// The peek's text in a read-only `CodeTextView` over the peek's own lines (no engine buffer behind it).
struct CodePeekTextHost: UIViewRepresentable {
    let peek: UUID
    let lines: [String]
    let selection: CodeSel

    func makeUIView(context: Context) -> CodeTextView {
        let view = Self.textView(lines: lines, selection: selection)
        context.coordinator.peek = peek
        DispatchQueue.main.async { [weak view] in view?.scrollCaretIntoView() }
        return view
    }

    func updateUIView(_ view: CodeTextView, context: Context) {
        guard context.coordinator.peek != peek else { return }
        context.coordinator.peek = peek
        view.cache = Self.cache(lines)
        view.selections = [selection]
        view.scrollCaretIntoView()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator { var peek: UUID? }

    /// A line cache over the peek's own (escaped) lines.
    static func cache(_ lines: [String]) -> CodeLineCache {
        let styled = lines.map { CodeStyledLine(text: $0, spans: [], styled: true) }
        return CodeLineCache(lineCount: UInt32(max(1, styled.count))) { first, n in
            let start = Int(first), end = min(styled.count, start + Int(n))
            return start < end ? Array(styled[start..<end]) : []
        }
    }

    /// A read-only text view over `lines` (already escaped), `selection` selected. It is connected to nothing: no
    /// command host, no engine, no keyboard bar (tests read it).
    static func textView(lines: [String], selection: CodeSel) -> CodeTextView {
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        view.readOnly = true
        view.showsKeyboardBar = false
        view.cache = cache(lines)
        view.selections = [selection]
        view.accessibilityLabel = AppLocalized("Read-only file outside the project")
        return view
    }
}
