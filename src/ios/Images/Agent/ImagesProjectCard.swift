import SwiftUI

struct ImagesProjectCard: Decodable {
    let path: String
    let title: String
    let width: Int
    let height: Int
    var projectID: ImagesProjectID? {
        let prefix = "/var/senko/shared/Images/"
        guard path.hasPrefix(prefix), path.hasSuffix(".pcraft") else { return nil }
        let name = String(path.dropFirst(prefix.count).dropLast(7))
        return UUID(uuidString:name).map(ImagesProjectID.init)
    }
    static func parse(_ body: String) -> Self? {
        guard body.utf8.count <= 4096, let bytes = body.data(using:.utf8),
              let card = try? JSONDecoder().decode(Self.self, from:bytes), card.projectID != nil,
              !card.title.isEmpty, card.title.count <= 120, card.width > 0, card.height > 0,
              card.width <= 16384, card.height <= 16384 else { return nil }
        return card
    }
}

final class ImagesProjectAttachment: HostedCardAttachment {
    let project: ImagesProjectCard
    init(_ project: ImagesProjectCard) {
        self.project = project
        super.init(language:ImagesProjectRenderer.language, cardHeight:136)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func makeContent(container: CardContainerView) -> AnyView { AnyView(ImagesProjectCardView(project:project,sessionId:context.sessionId)) }
}
enum ImagesProjectRenderer: RichBlockRenderer {
    static let language = "image-project"
    static let maxBytes = 4096
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        ImagesProjectCard.parse(body).map(ImagesProjectAttachment.init)
    }
}
struct ImagesProjectCardView: View {
    let project: ImagesProjectCard
    /// The chat the card is in; its window shows the project.
    var sessionId: String?
    @State private var thumbnail: UIImage?
    @State private var error: String?
    var body: some View {
        HStack(spacing:12) {
            Group {
                if let thumbnail { Image(uiImage:thumbnail).resizable().scaledToFit() }
                else { Image(systemName:"photo.on.rectangle").senkoIcon(SenkoIconSize.display).foregroundStyle(SenkoColor.ember) }
            }.frame(width:80, height:100).accessibilityHidden(true)
            VStack(alignment:.leading, spacing:8) {
                Text(project.title).senkoType(.headline, emphasis: true).lineLimit(1)
                Text("\(project.width) × \(project.height) · Editable project").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                if let error { Text(error).senkoType(.caption).foregroundStyle(SenkoColor.error) }
                Button("Open Image", systemImage: "arrow.up.forward.app") {
                    guard let id = project.projectID else { return }
                    Task {
                        do {
                            _ = try await ImagesCoordinator.shared.inspect(id)
                            DeepLinkCoordinator.shared.requestImageProject(await ImagesCoordinator.shared.projectURL(id), from: sessionId)
                        } catch { self.error = ImagesEditorModel.message(error) }
                    }
                }.buttonStyle(.senko(.secondary, size: .inCard)).accessibilityIdentifier("image-project.card.open")
            }.frame(maxWidth:.infinity, alignment:.leading)
        }.padding(12).chatRichCardSurface()
        .task {
            guard let id = project.projectID, let output = try? await ImagesCoordinator.shared.export(id, format:"png") else { return }
            thumbnail = UIImage(data:output.bytes)
        }
    }
}
