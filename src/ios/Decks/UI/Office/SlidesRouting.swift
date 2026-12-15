import SwiftUI
import UniformTypeIdentifiers

/// Presents what Slides controls ask for — a typed form, More Tools, the review sheet, a file import — from the view
/// it's attached to. DeckScreen's root and the Aa sheet each attach one, so a sheet opens over the sheet it was asked
/// from (SwiftUI presents one sheet per view). The + grid has none of its own: it closes on a hand-off, so its requests
/// go to the root's, which waits for the grid to leave (`after`, Docs' OfficeFormatQueue) before presenting.
/// One sheet for all three kinds (and the top bar's ⋯ › More Tools…, `moreTools`, and the phone ⋯ › Review, `review`),
/// so the editor's chain of presentations stays short.
struct SlidesRouting: ViewModifier {
    @Bindable var model: DeckModel
    var dismiss: () -> Void = {}
    /// Runs a presentation now, or once whatever sheet is in its way has gone.
    var after: (@escaping () -> Void) -> Void = { $0() }
    /// More Tools asked for from outside the routed views (the top bar's ⋯), on this catalog group.
    var moreTools: Binding<String?>
    /// The review sheet asked for from outside the routed views (the phone ⋯ menu's Review), on this native query.
    var review: Binding<String?>
    /// Something this router presented has gone (DeckScreen takes its ⌘Z responder back).
    var ended: () -> Void = {}
    @State private var route: Route?
    @State private var pendingImport: Import?
    @State private var importing = false

    private enum Route: Identifiable {
        case form(SlidesFormRequest), moreTools(String), review(String)
        var id: String {
            switch self {
            case .form(let request): "form." + request.id.uuidString
            case .moreTools(let group): "moretools." + group
            case .review(let kind): "review." + kind
            }
        }
    }
    private struct Import { let id: String; let media: DeckValue?; let revision: Double }

    init(model: DeckModel, dismiss: @escaping () -> Void = {}, after: @escaping (@escaping () -> Void) -> Void = { $0() },
         moreTools: Binding<String?> = .constant(nil), review: Binding<String?> = .constant(nil), ended: @escaping () -> Void = {}) {
        self.model = model
        self.dismiss = dismiss
        self.after = after
        self.moreTools = moreTools
        self.review = review
        self.ended = ended
    }

    private var shown: Binding<Route?> {
        Binding(get: { route ?? moreTools.wrappedValue.map(Route.moreTools) ?? review.wrappedValue.map(Route.review) },
                set: { if $0 == nil { route = nil; moreTools.wrappedValue = nil; review.wrappedValue = nil } })
    }

    func body(content: Content) -> some View {
        content
            .environment(\.slidesRouter, SlidesRouter(
                form: { control in after { route = .form(SlidesFormRequest(control: control)) } },
                moreTools: { group in after { route = .moreTools(group) } },
                importer: { id, media in
                    let request = Import(id: id, media: media, revision: model.state["revision"].number)
                    after { pendingImport = request; importing = true }
                },
                review: { kind in after { route = .review(kind) } },
                dismiss: dismiss))
            .sheet(item: shown, onDismiss: ended) { route in
                switch route {
                case .form(let request): DeckControlForm(model: model, control: request.control)
                case .moreTools(let group): SlidesMoreTools(model: model, group: group)
                case .review(let kind): SlidesReviewSheet(model: model, kind: kind)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                defer { pendingImport = nil; ended() }
                switch result {
                case .success(let urls):
                    if let url = urls.first, let request = pendingImport {
                        Task { await model.importMedia(url, id: request.id, media: request.media, expected: request.revision); dismiss() }
                    }
                case .failure(let error): model.error = error.localizedDescription
                }
            }
    }
}
