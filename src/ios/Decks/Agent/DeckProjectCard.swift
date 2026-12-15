import SwiftUI

struct DeckProjectCard: Decodable {
    let path: String
    let title: String
    let slides: Int
    var projectID: UUID? {
        let prefix = DeckWorker.agentPrefix, suffix = ".deckcraft"
        guard path.hasPrefix(prefix), path.hasSuffix(suffix) else { return nil }
        return UUID(uuidString: String(path.dropFirst(prefix.count).dropLast(suffix.count)))
    }
    static func parse(_ body: String) -> Self? {
        guard body.utf8.count <= 4096, let card = try? JSONDecoder().decode(Self.self,from:Data(body.utf8)), card.projectID != nil,
              !card.title.isEmpty, card.title.count <= 120, (0...2000).contains(card.slides) else { return nil }
        return card
    }
}
final class DeckProjectAttachment: HostedCardAttachment {
    let project: DeckProjectCard
    init(_ project: DeckProjectCard) { self.project = project; super.init(language:DeckProjectRenderer.language,cardHeight:136) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func makeContent(container: CardContainerView) -> AnyView { AnyView(DeckProjectCardView(project:project,sessionId:context.sessionId)) }
}
enum DeckProjectRenderer: RichBlockRenderer {
    static let language = "slide-project"
    static let maxBytes = 4096
    static func makeAttachment(body:String,context:RichBlockContext)->HostedCardAttachment? { DeckProjectCard.parse(body).map(DeckProjectAttachment.init) }
}
struct DeckProjectCardView: View {
    let project: DeckProjectCard
    /// The chat the card is in; its window shows the deck.
    var sessionId: String?
    @State private var thumbnail: UIImage?
    @State private var error: String?
    var body: some View {
        HStack(spacing:SenkoSpace.s12) {
            Group { if let thumbnail { Image(uiImage:thumbnail).resizable().scaledToFit() } else { Image(systemName:"rectangle.on.rectangle").senkoIcon(SenkoIconSize.display).foregroundStyle(SenkoColor.ember) } }.frame(width:80,height:100).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:SenkoSpace.s8) {
                Text(project.title).senkoType(.headline).foregroundStyle(SenkoColor.ink).lineLimit(1)
                Text("\(project.slides) slides · Editable presentation").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                if let error { Text(SlidesMessages.shown(error)).senkoType(.caption).foregroundStyle(SenkoColor.error) }
                Button("Open Slides", systemImage: "arrow.up.forward.app") {
                    guard let id=project.projectID else {return}
                    Task { do { _ = try await DeckWorker.shared.agentRead(id,action:"inspect"); NotificationCenter.default.post(.senkoDecksOpen(id,from:sessionId)) } catch {self.error=error.localizedDescription} }
                }.buttonStyle(.senko(.secondary, size: .inCard)).accessibilityIdentifier("slide-project.card.open")
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.padding(SenkoSpace.s12).chatRichCardSurface()
        .task { if let id=project.projectID,let bytes=try? await DeckWorker.shared.agentThumbnail(id) {thumbnail=UIImage(data:bytes)} }
    }
}
