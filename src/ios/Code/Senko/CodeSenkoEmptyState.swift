import SwiftUI

/// What Senko's panel shows while the project's chat has no messages (the shared panel's empty-state slot): the ember
/// Senko mark, "Tell Senko what you want to change in <project>." and three examples built from the project, each an
/// icon and a label (`code.senko.empty.example.<n>`). A tap puts the example in the composer, to send or change. Android
/// twin: code/senko/CodeSenkoEmptyState.kt.
struct CodeSenkoEmptyState: View {
    let host: CodeEditorHost

    struct Example: Equatable {
        let symbol: String
        let text: String
    }

    /// "Explain this project", "Find where <name> is handled" and "Run the tests". The name is the source file in view
    /// (its name without the extension), else another open source file's, else the project's.
    @MainActor
    static func examples(project: String, workspace: CodeWorkspaceModel?) -> [Example] {
        let source = { (tab: CodeTab) in tab.kind == .text && !["plain", "markdown"].contains(tab.language) }
        let tab = workspace?.active.flatMap { source($0) ? $0 : nil } ?? workspace?.tabs.first(where: source)
        let subject = tab.map { ($0.name as NSString).deletingPathExtension } ?? project
        return [Example(symbol: "text.book.closed", text: AppLocalized("Explain this project")),
                Example(symbol: "magnifyingglass", text: AppLocalized("Find where \(subject) is handled")),
                Example(symbol: "checkmark.circle", text: AppLocalized("Run the tests"))]
    }

    var body: some View {
        let examples = Self.examples(project: host.project.title, workspace: host.workspace)
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SenkoMark.image(size: .emptyState).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                    Text(AppLocalized("Tell Senko what you want to change in \(host.project.title)."))
                        .senkoType(.title)
                        .foregroundStyle(SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("code.senko.empty.title")
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(examples.enumerated()), id: \.offset) { index, example in
                            Button { host.chat.vm?.inputText = example.text } label: {
                                Label { Text(verbatim: example.text).multilineTextAlignment(.leading) } icon: {
                                    Image(systemName: example.symbol).foregroundStyle(SenkoColor.secondary)
                                }
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            .buttonStyle(.senko(.secondary))
                            .accessibilityIdentifier("code.senko.empty.example.\(index)")
                        }
                    }
                }
                .frame(maxWidth: 472, alignment: .leading).padding(24)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("code.senko.empty")
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
            }
        }
        // Under Duo's side rail a scroll view that touches the safe area's edge, and paper that ignores it, would take the
        // touches of the workspace's ✕ and Undo. A line's width of room keeps the one beside the rail, as the Files list.
        .padding(.horizontal, SenkoBorder.regular)
        .background(SenkoColor.paper, ignoresSafeAreaEdges: [])
    }
}
