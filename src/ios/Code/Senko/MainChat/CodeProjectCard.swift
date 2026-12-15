import SwiftUI

/// The `code-project` card `senko-code open` and `ask` return: the project, and the task handed to Senko there. A tap on
/// Open in Code shows the project on Senko, where the hand-off is. Registered only while `CodeFeature` is on
/// (`RichBlockRegistry.defaultRenderers(code:)`). Android twin: code/senko/CodeProjectCard.kt (Task 10).
struct CodeProjectCard: Decodable, Equatable {
    let id: String
    let name: String
    let task: String?

    static let maxBytes = 4096
    /// The most of a task the card keeps (it shows three lines); the project's chat has it whole.
    static let maxTaskCharacters = 600

    var projectID: CodeProjectID? { UUID(uuidString: id).map(CodeProjectID.init(raw:)) }

    /// nil for a body over 4,096 bytes, an id that isn't a project id, or an empty or overlong name.
    static func parse(_ body: String) -> Self? {
        guard body.utf8.count <= maxBytes, let bytes = body.data(using: .utf8),
              let card = try? JSONDecoder().decode(Self.self, from: bytes), card.projectID != nil,
              !card.name.isEmpty, card.name.count <= 120, (card.task?.count ?? 0) <= maxTaskCharacters + 1 else { return nil }
        return card
    }

    /// The fenced block the tool prints, with the task cut to `maxTaskCharacters`.
    static func fence(id: String, name: String, task: String?) -> String {
        var card: [String: Any] = ["id": id, "name": String(name.prefix(120))]
        if let task {
            card["task"] = task.count > maxTaskCharacters ? String(task.prefix(maxTaskCharacters)) + "…" : task
        }
        let bytes = (try? JSONSerialization.data(withJSONObject: card, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return "```code-project\n" + (String(data: bytes, encoding: .utf8) ?? "{}") + "\n```"
    }
}

final class CodeProjectAttachment: HostedCardAttachment {
    let project: CodeProjectCard
    init(_ project: CodeProjectCard) {
        self.project = project
        super.init(language: CodeProjectRenderer.language, cardHeight: 112)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func makeContent(container: CardContainerView) -> AnyView {
        AnyView(CodeProjectCardView(project: project, sessionId: context.sessionId))
    }
}

enum CodeProjectRenderer: RichBlockRenderer {
    static let language = "code-project"
    static let maxBytes = CodeProjectCard.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        CodeProjectCard.parse(body).map(CodeProjectAttachment.init)
    }
}

struct CodeProjectCardView: View {
    let project: CodeProjectCard
    /// The chat the card is in; its window shows the project.
    var sessionId: String?
    @State private var missing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                Text(project.name).senkoType(.headline).foregroundStyle(SenkoColor.ink).lineLimit(1)
                Spacer(minLength: 8)
                Button(action: open) {
                    Label(AppLocalized("Open in Code"), systemImage: "arrow.up.forward.square").lineLimit(1)
                }
                .buttonStyle(.senko(.secondary, size: .inCard))
                .senkoType(.body, emphasis: true)
                .accessibilityIdentifier("code-project.card.open")
            }
            Group {
                if missing {
                    Text(AppLocalized("This project isn’t in Code any more.")).foregroundStyle(SenkoColor.ember)
                } else if let task = project.task {
                    Text(task).foregroundStyle(SenkoColor.secondary)
                } else {
                    Text(AppLocalized("Code project")).foregroundStyle(SenkoColor.secondary)
                }
            }
            .senkoType(.footnote)
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("code-project.card.task")
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code-project.card")
    }

    /// The project on Senko, as its chat-list row opens it, in this chat's window.
    private func open() {
        let ref = DocumentRef(kind: CodeEditorHost.kind, id: project.id, name: project.name)
        let session = sessionId
        missing = !CodeEditorDocuments.open(ref) { DeepLinkCoordinator.shared.requestCodeProject($0, from: session) }
    }
}
