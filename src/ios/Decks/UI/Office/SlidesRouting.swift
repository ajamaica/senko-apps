import PhotosUI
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
    /// One of the tools with a flow of their own asked for from outside the routed views (the phone ⋯ menu's Find and Compare).
    var flow: Binding<SlidesRouter.Flow?>
    /// Something this router presented has gone (DeckScreen takes its ⌘Z responder back).
    var ended: () -> Void = {}
    @State private var route: Route?
    @State private var pendingImport: Import?
    @State private var importing = false
    @State private var pickingPhotos = false
    /// The import to pick a file for once the sheet that asked has gone (SwiftUI won't present over a sheet still leaving).
    @State private var pickNext: String?
    @State private var photos: [PhotosPickerItem] = []

    private enum Route: Identifiable {
        case form(SlidesFormRequest), moreTools(String), review(String)
        case find, reuse(SlideReuse.Source), album([PhotosPickerItem]), compare(another: Bool)
        var id: String {
            switch self {
            case .find: "find"
            case .reuse(let source): "reuse." + source.id.uuidString
            case .album: "album"
            case .compare: "compare"
            case .form(let request): "form." + request.id.uuidString
            case .moreTools(let group): "moretools." + group
            case .review(let kind): "review." + kind
            }
        }
    }
    private struct Import { let id: String; let media: DeckValue?; let revision: Double }

    init(model: DeckModel, dismiss: @escaping () -> Void = {}, after: @escaping (@escaping () -> Void) -> Void = { $0() },
         moreTools: Binding<String?> = .constant(nil), review: Binding<String?> = .constant(nil),
         flow: Binding<SlidesRouter.Flow?> = .constant(nil), ended: @escaping () -> Void = {}) {
        self.model = model
        self.dismiss = dismiss
        self.after = after
        self.moreTools = moreTools
        self.review = review
        self.flow = flow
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
                tool: { tool in after { start(tool) } },
                dismiss: dismiss))
            .sheet(item: shown, onDismiss: {
                ended()
                if let id = pickNext { pickNext = nil; pick(id) }
            }) { shownRoute in
                switch shownRoute {
                case .form(let request): DeckControlForm(model: model, control: request.control)
                case .moreTools(let group): SlidesMoreTools(model: model, group: group)
                case .review(let kind): SlidesReviewSheet(model: model, kind: kind)
                case .find: SlidesFindSheet(model: model)
                case .reuse(let source): SlidesReuseSheet(model: model, source: source)
                case .album(let first): SlidesAlbumSheet(model: model, first: first)
                case .compare(let another):
                    // Compare Another File: the picker opens once this sheet has gone.
                    SlidesCompareSheet(model: model, offersAnother: another) { pickNext = "review.compare"; route = nil }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: SlidePresentationFiles.ids.contains(pendingImport?.id ?? "") ? SlidePresentationFiles.types : [.data],
                          allowsMultipleSelection: false) { result in
                let request = pendingImport
                defer { pendingImport = nil; ended() }
                switch result {
                case .success(let urls):
                    guard let url = urls.first, let request else { return }
                    switch request.id {
                    case "slide.reuse": Task { await listReuse(url) }
                    case "review.compare":
                        Task {
                            // The engine asks for its pane after a comparison; the Compare sheet is that pane here.
                            await model.importMedia(url, id: request.id, media: nil, expected: request.revision, panes: false)
                            if model.error == nil { route = .compare(another: false) }
                        }
                    default: Task { await model.importMedia(url, id: request.id, media: request.media, expected: request.revision); dismiss() }
                    }
                case .failure(let error): model.error = error.localizedDescription
                }
            }
            .photosPicker(isPresented: $pickingPhotos, selection: $photos, maxSelectionCount: SlideAlbum.maxPhotos, matching: .images)
            .onChange(of: photos) { _, picked in
                guard !picked.isEmpty else { return }
                photos = []
                route = .album(picked)
            }
            .onChange(of: flow.wrappedValue) { _, asked in
                guard let asked else { return }
                flow.wrappedValue = nil
                after { start(asked) }
            }
    }

    private func start(_ tool: SlidesRouter.Flow) {
        switch tool {
        case .find: route = .find
        case .reuse: pick("slide.reuse")
        case .album: pickingPhotos = true
        case .compare:
            // A comparison already running opens on its changes; otherwise the file to compare with is picked first.
            Task {
                if await model.compareChanges().isEmpty { pick("review.compare") } else { route = .compare(another: true) }
            }
        }
    }

    /// Opens the file picker for import `id`.
    private func pick(_ id: String) {
        pendingImport = Import(id: id, media: nil, revision: model.state["revision"].number)
        importing = true
    }

    /// Reuse Slides: reads the picked file, lists its slides (`slide.reuseList`) and opens the sheet on them. A file over
    /// the limit, or one that is not a presentation, is said in the editor's error banner.
    private func listReuse(_ url: URL) async {
        let name = url.lastPathComponent
        let bytes: Data? = await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, SlideReuse.tooLarge(size) { return Data?.none }
            return try? Data(contentsOf: url, options: .mappedIfSafe)
        }.value
        guard let bytes, !SlideReuse.tooLarge(bytes.count) else {
            model.error = AppLocalized("This file is too large to reuse slides from. Choose one under 10 MB.")
            return
        }
        do {
            let listed = try await model.worker.query("slide.reuseList", SlideReuse.listParams(name: name, bytes: bytes), projectID: model.snapshot?.projectID)
            route = .reuse(SlideReuse.Source(name: name, bytes: bytes, slides: SlideReuse.slides(listed)))
        } catch {
            model.error = error.localizedDescription
        }
    }
}
