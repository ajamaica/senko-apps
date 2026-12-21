import SwiftUI
import UniformTypeIdentifiers
import CoreTransferable
import ImagePlayground
import PhotosUI

struct ImagesExport: Identifiable, Transferable {
    let id = UUID()
    let bytes: Data
    var format: String = "png"
    var title: String = "Image"
    var warnings: [String] = []
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { (item: ImagesExport) in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ImagesExports").appendingPathComponent(item.id.uuidString)
            try FileManager.default.createDirectory(at:directory, withIntermediateDirectories:true)
            let name = item.title.replacingOccurrences(of:"/", with:"-") + "." + item.format
            let url = directory.appendingPathComponent(name)
            try item.bytes.write(to:url, options:.atomic)
            return SentTransferredFile(url)
        }
            .suggestedFileName { $0.title + "." + $0.format }
    }
}

struct ImagesShareSheet: View {
    let item: ImagesExport
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Image(systemName: "photo").senkoIcon(SenkoIconSize.display).foregroundStyle(SenkoColor.ember)
                Text("Export \(item.format.uppercased())").senkoType(.title, emphasis: true)
                Text("Share this image or save a copy to Files. Your editable project stays in Images.")
                    .senkoType(.headline, plain: true)
                    .foregroundStyle(SenkoColor.secondary).multilineTextAlignment(.center)
                ForEach(item.warnings, id:\.self) { Text($0).senkoType(.footnote).foregroundStyle(SenkoColor.secondary) }
                ShareLink(item: item, preview: SharePreview("Image", image: Image(systemName: "photo"))) {
                    Label("Share \(item.format.uppercased())", systemImage: "square.and.arrow.up")
                }.buttonStyle(.senko(.primary, fullWidth: false)).accessibilityIdentifier("images.share.png")
            }.padding(SenkoSpace.s24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SenkoColor.paper)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button { dismiss() } label: { Label("Done", systemImage: "checkmark").labelStyle(.titleAndIcon) }.frame(minHeight: 44).accessibilityIdentifier("images.share.done") } }
        }.tint(SenkoColor.ember)
    }
}

struct ImagesLibraryView: View {
    @Binding var inbox: URL?
    /// Production's Videos | Images | Terminal switch, shown inside this stack under the nav bar.
    var switcher: AnyView? = nil
    init(inbox: Binding<URL?> = .constant(nil), switcher: AnyView? = nil) { _inbox = inbox; self.switcher = switcher }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.supportsImagePlayground) private var supportsImagePlayground
    @Environment(\.senkoIsStandaloneWindow) private var isStandaloneWindow
    @State private var listing = ImagesLibraryListing()
    @State private var importing = false
    @State private var pickingPhoto = false
    @State private var photo: PhotosPickerItem?
    @State private var creating = false
    @State private var creatingWithPlayground = false
    @State private var newTitle = "Untitled"
    @State private var newWidth = "1920"
    @State private var newHeight = "1080"
    @State private var newFormat = "landscape"
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editor: ImagesEditorModel?
    @State private var sharing: ImagesExport?
    @State private var renaming: ImagesSummary?
    @State private var deleting: ImagesSummary?
    @State private var name = ""
    @State private var error: String?
    @State private var busy = false
    /// iPhone Duo's side rail (see `tracksSideRail`).
    @State private var sideRail = WindowMetrics.hasSideRail()
    private let coordinator = ImagesCoordinator.shared

    var body: some View {
        NavigationStack {
            Group {
                if listing.projects.isEmpty {
                    SenkoEmptyState(title: "No images yet", message: "Start with a blank canvas or import a photo or project.", symbol: "photo") {
                        Button { creating = true } label: { Label("New Image", systemImage: "plus") }
                            .buttonStyle(.senko(.primary)).accessibilityIdentifier("images.empty.new")
                        importMenu.buttonStyle(.senko(.secondary)).accessibilityIdentifier("images.import")
                    }
                } else {
                    // Office's list: grouped rows, swipe to delete, hold for Rename, Export and Delete.
                    List {
                        ForEach(listing.projects) { project in
                            HStack(spacing: 8) {
                            Button { open(project) } label: {
                                HStack(spacing: 14) {
                                    thumbnail(project)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(project.title).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink).lineLimit(2)
                                        Text(project.modified, format: .relative(presentation: .named)).senkoType(.micro).foregroundStyle(SenkoColor.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }.contentShape(Rectangle()).accessibilityElement(children: .combine)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("images.project.\(project.title)")
                            Menu { projectActions(project) } label: { SenkoCircleLabel(symbol: "ellipsis") }.accessibilityLabel("More")
                            }
                            .frame(minHeight: 88)
                            .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
                            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .listRowSeparatorTint(SenkoColor.line)
                            .listRowBackground(SenkoColor.paper)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { deleting = project } label: { Label("Delete", systemImage: "trash") }
                            }
                            .contextMenu { projectActions(project) }
                        }
                    }
                    .listStyle(.plain).senkoSettingsPage()
                    .frame(maxWidth: OfficeLayout.listMaxWidth)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(SenkoColor.paper)
            .safeAreaInset(edge: .top, spacing: 0) { if let switcher { switcher } }
            .safeAreaInset(edge: .bottom) {
                if listing.unreadableCount > 0 {
                    Text("\(listing.unreadableCount) unreadable project(s) were preserved.")
                        .senkoType(.footnote).padding(SenkoSpace.s16).frame(maxWidth: .infinity).background(SenkoColor.surface)
                }
            }
            .senkoNavigationTitle(Text("Images"))
            .toolbar {
                // An X like Voice, Camera and Files: every screen Home opens closes the same way.
                // Both move to iPhone Duo's side rail while it shows (see `sideRailActions`).
                ToolbarItem(placement: .topBarLeading) {
                    if !sideRail && !isStandaloneWindow { closeButton }
                }.sharedBackgroundVisibility(.hidden)
                // One + menu, like Office: new first, then the imports.
                ToolbarItem(placement: .topBarTrailing) {
                    if !sideRail { addMenu }
                }.sharedBackgroundVisibility(.hidden)
            }
            .sideRailActions(sideRail) { closeButton.buttonStyle(.plain); addMenu }
            .tracksSideRail($sideRail)
            .disabled(busy)
            .overlay {
                if busy {
                    VStack(spacing: SenkoSpace.s8) {
                        SenkoSpinner()
                        Text("Opening image…").senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    }
                    .padding(SenkoSpace.s16).background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .tint(SenkoColor.ember).foregroundStyle(SenkoColor.ink)
        .interactiveDismissDisabled(busy)
        .task { await refresh(); await testFixtureIfRequested(); consumeInbox() }
        .photosPicker(isPresented:$pickingPhoto, selection:$photo, matching:.images, preferredItemEncoding:.compatible)
        .onChange(of:photo) { _, item in
            guard let item else { return }
            run {
                defer { photo = nil }
                let image = try await ImagesImportedImage.loadPhoto(item)
                let owner = UUID()
                let snapshot = try await coordinator.importImage(image, owner:owner)
                editor = ImagesEditorModel(snapshot:snapshot, owner:owner, coordinator:coordinator)
            }
        }
        .onChange(of:inbox) { _, _ in consumeInbox() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image, .data]) { result in
            switch result {
            case .success(let url):
                run {
                    let owner = UUID()
                    let snapshot = try await coordinator.importPickedFile(from: url, owner: owner)
                    editor = ImagesEditorModel(snapshot: snapshot, owner: owner, coordinator: coordinator)
                }
            case .failure(let failure):
                let cocoa = failure as NSError
                if cocoa.domain != NSCocoaErrorDomain || cocoa.code != NSUserCancelledError {
                    error = ImagesEditorModel.message(failure)
                }
            }
        }
        .imagePlaygroundSheet(isPresented: $creatingWithPlayground) { url in
            run {
                let owner = UUID()
                let snapshot = try await coordinator.importPickedFile(from: url, owner: owner)
                editor = ImagesEditorModel(snapshot: snapshot, owner: owner, coordinator: coordinator)
            }
        }
        .imagePlaygroundOptions(ImagePlaygroundOptions())
        .fullScreenCover(item: $editor, onDismiss: { Task { await refresh() } }) { model in
            ImagesEditorView(model: model) { editor = nil }
                .siriOnScreen(SenkoSiriOnScreen.image(model.id), title: AppLocalized("Image"))
        }
        .sheet(item: $sharing) { ImagesShareSheet(item: $0) }
        .sheet(isPresented:$creating) {
            newImage.presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large]).presentationDragIndicator(.visible)
        }
        .alert("Rename Image", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name).accessibilityIdentifier("images.rename.name")
            Button("Save") {
                if let project = renaming { run { try await coordinator.rename(project.id, title: name); await refresh() } }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("Delete Image?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { project in
            Button("Delete", role: .destructive) { run { try await coordinator.delete(project.id); await refresh() }; deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { project in Text("“\(project.title)” will be permanently deleted. The source file is unchanged.") }
        .alert("Images", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private var closeButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
            .accessibilityLabel("Close").accessibilityIdentifier("images.close")
    }

    private var addMenu: some View {
        Menu {
            Button("New Image", systemImage: "photo.badge.plus") { creating = true }.accessibilityIdentifier("images.library.create")
            if supportsImagePlayground {
                Button("Image Playground…", systemImage: "wand.and.stars") { creatingWithPlayground = true }.accessibilityIdentifier("images.library.playground")
            }
            Divider()
            Button("Import from Photos…", systemImage: "photo.on.rectangle") { pickingPhoto = true }.accessibilityIdentifier("images.library.importPhotos")
            Button("Import from Files…", systemImage: "folder") { importing = true }.accessibilityIdentifier("images.library.importFiles")
        } label: { SenkoCircleLabel(symbol: "plus") }
            .accessibilityLabel("New or Import").accessibilityIdentifier("images.library.add")
    }

    /// The same sheet as New video: a name, a format with its size underneath, then (for Custom) the size.
    private var newImage: some View {
        NavigationStack {
            Form {
                Section { TextField("Image name", text: $newTitle).autocorrectionDisabled() }
                Section {
                    Picker("Format", selection: $newFormat) {
                        Label("Landscape · 16:9", systemImage: "rectangle").tag("landscape")
                        Label("Portrait · 9:16", systemImage: "rectangle.portrait").tag("portrait")
                        Label("Square · 1:1", systemImage: "square").tag("square")
                        Label("Custom", systemImage: "slider.horizontal.3").tag("custom")
                    }.pickerStyle(.inline).labelsHidden()
                } header: { Text("Format") } footer: {
                    if let size = Self.formatSize(newFormat) { Text("\(size.width) × \(size.height)") }
                }
                if newFormat == "custom" {
                    Section("Size") {
                        sizeRow("Width") {
                            TextField("Width in pixels", text: $newWidth).keyboardType(.numberPad).keepsLeftToRight().monospacedDigit()
                            Text("px").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                        }
                        sizeRow("Height") {
                            TextField("Height in pixels", text: $newHeight).keyboardType(.numberPad).keepsLeftToRight().monospacedDigit()
                            Text("px").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                        }
                    }
                }
            }.senkoNavigationTitle(Text("New image"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { creating = false } label: { SenkoCircleLabel(symbol: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel("Cancel")
                    }.sharedBackgroundVisibility(.hidden)
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            let size = Self.formatSize(newFormat) ?? Int(newWidth).flatMap { w in Int(newHeight).map { (width: w, height: $0) } }
                            guard let size else { error = "Enter whole pixel dimensions."; return }
                            creating = false
                            run {
                                let owner = UUID()
                                let value = try await coordinator.create(title: newTitle, width: size.width, height: size.height, owner: owner)
                                editor = ImagesEditorModel(snapshot: value, owner: owner, coordinator: coordinator)
                            }
                        } label: { Label("Create", systemImage: "plus").labelStyle(.titleAndIcon) }
                            .disabled(busy).accessibilityIdentifier("images.create.confirm")
                    }
                }.senkoSettingsPage()
        }.tint(SenkoColor.ember)
    }
    /// Pixel size of a format preset; nil for Custom.
    static func formatSize(_ format: String) -> (width: Int, height: Int)? {
        switch format {
        case "landscape": (1920, 1080)
        case "portrait": (1080, 1920)
        case "square": (1080, 1080)
        default: nil
        }
    }

    /// A field with its visible name leading; the field keeps its own, fuller accessibility label.
    private func sizeRow<Field: View>(_ title: LocalizedStringKey, @ViewBuilder field: () -> Field) -> some View {
        HStack(spacing: 12) {
            Text(title).frame(width: 64, alignment: .leading).accessibilityHidden(true)
            field()
        }
    }

    private var importMenu: some View {
        Menu {
            if supportsImagePlayground {
                Button("Image Playground…", systemImage: "wand.and.stars") { creatingWithPlayground = true }
            }
            Button("From Photos", systemImage:"photo.on.rectangle") { pickingPhoto = true }
            Button("From Files", systemImage:"folder") { importing = true }
        } label: { Label("Import Image", systemImage: "square.and.arrow.down") }
    }

    @ViewBuilder private func projectActions(_ project: ImagesSummary) -> some View {
        Button("Rename", systemImage: "pencil") { name = project.title; renaming = project }
        Button("Export PNG", systemImage: "square.and.arrow.up") { export(project.id) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = project }
    }
    private func thumbnail(_ project: ImagesSummary) -> some View {
        SuiteThumbnail {
            Group {
                if let image = UIImage(data: project.thumbnail) { Image(uiImage: image).resizable().scaledToFit().padding(4) }
                else { Image(systemName: "photo").senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.ink) }
            }
        }
    }
    private func open(_ project: ImagesSummary) {
        run {
            let owner = UUID()
            let snapshot = try await coordinator.open(project.id, owner: owner)
            editor = ImagesEditorModel(snapshot: snapshot, owner: owner, coordinator: coordinator)
        }
    }
    private func consumeInbox() {
        guard let url = inbox else { return }
        inbox = nil
        run {
            let id = try await coordinator.projectID(for:url)
            // A document chat's tap (ImagesEditorDocuments) wants the panel: taken here, by this window's library only.
            let ask = ImagesEditorDocuments.takeAskRequest(for: id)
            // Siri's "crop" and "straighten" open the image on a tool (SenkoPhotoSiri).
            let tool = SenkoPhotoSiri.takeTool(for: id)
            if let editor, editor.id == id {
                if ask { editor.openAsk(withSelection: false) }
                if let tool { editor.openTool(tool) }
                return
            }
            guard editor == nil else { throw ImagesFailure.busy }
            let owner = UUID()
            let snapshot = try await coordinator.open(id, owner:owner)
            let model = ImagesEditorModel(snapshot:snapshot, owner:owner, coordinator:coordinator)
            model.askOnAppear = ask
            if let tool { model.openTool(tool) }
            editor = model
        }
    }
    private func export(_ id: ImagesProjectID) {
        run { sharing = ImagesExport(bytes: try await coordinator.exportPNG(id)) }
    }
    private func refresh() async {
        do { listing = try await coordinator.list() }
        catch { self.error = ImagesEditorModel.message(error) }
    }
    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() } catch { self.error = ImagesEditorModel.message(error) }
        }
    }
    private func testFixtureIfRequested() async {
        #if DEBUG
        // Explicit launch flag + UUID-isolated store; no production sample documents.
        guard ProcessInfo.processInfo.arguments.contains("-imagesTestFixture"),
              let folder = UserDefaults.standard.string(forKey: "imagesTestFolder"), UUID(uuidString: folder) != nil,
              listing.projects.isEmpty, listing.unreadableCount == 0 else { return }
        do {
            let owner = UUID()
            let value = try await coordinator.importPNG(ImagesTestFixture.png, title: "UI Test Image", owner: owner)
            try await coordinator.close(value.version.project, owner: owner)
            await refresh()
        } catch { self.error = ImagesEditorModel.message(error) }
        #endif
    }
}
