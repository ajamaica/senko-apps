import PhotosUI
import SwiftUI

/// Photo Album (Insert › Media, the Insert panel): the photos picked in the system picker, how they are laid out and framed,
/// and Create Album, which adds the album's slides to the open presentation (`insert.photoAlbum`). Each photo is
/// re-encoded small enough for the command's input (SlideAlbum). Android twin: SlidesAlbumSheet.kt.
struct SlidesAlbumSheet: View {
    @Bindable var model: DeckModel
    /// The photos picked before the sheet opened.
    let first: [PhotosPickerItem]
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [SlideAlbum.Photo] = []
    @State private var options = SlideAlbum.Options()
    @State private var adding = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var loading = false
    /// Some picked photos didn't fit the album's limits, or couldn't be read.
    @State private var leftOut = false
    @State private var failure: String?

    private var room: Int { max(1, SlideAlbum.maxPhotos - photos.count) }

    var body: some View {
        SenkoSheetScaffold(title: "Photo Album", // l10n-keys
                           closeID: "slides.album.close", close: { dismiss() }) {
            SlidesSheetFailure(model: model, failure: $failure, owner: "slides.album")
            HStack(spacing: SenkoSpace.s12) {
                if loading { SenkoSpinner(.small) }
                Text("\(photos.count) photos").senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                    .accessibilityIdentifier("slides.album.count")
                Spacer(minLength: SenkoSpace.s8)
                Button { adding = true } label: { Label("Add Photos", systemImage: "photo.badge.plus") }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                    .disabled(loading || photos.count >= SlideAlbum.maxPhotos)
                    .accessibilityIdentifier("slides.album.add")
            }
            if leftOut {
                Text("Some photos were left out. An album takes up to 24 photos and 10 MB.")
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .accessibilityIdentifier("slides.album.leftOut")
            }
            VStack(spacing: SenkoSpace.s0) {
                choice("Picture layout", // l10n-keys
                       id: "slides.album.layout", selection: $options.layout, all: SlideAlbum.Layout.allCases) { SlideAlbum.words($0) }
                if SlideAlbum.offersFrame(options.layout) {
                    choice("Frame shape", // l10n-keys
                           id: "slides.album.frame", selection: $options.frame, all: SlideAlbum.Frame.allCases) { SlideAlbum.words($0) }
                }
                Toggle(isOn: $options.captions) { Text("Captions below all pictures").senkoType(.body) }
                    .frame(minHeight: SenkoControl.hitArea)
                    .accessibilityIdentifier("slides.album.captions")
                Toggle(isOn: $options.grayscale) { Text("All pictures black and white").senkoType(.body) }
                    .frame(minHeight: SenkoControl.hitArea)
                    .accessibilityIdentifier("slides.album.grayscale")
            }
            Text("The album's slides are added to this presentation.")
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
        } footer: {
            Button { create() } label: {
                Label("Create Album", systemImage: "photo.on.rectangle.angled").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.primary))
            .disabled(photos.isEmpty || loading || model.busy)
            .accessibilityIdentifier("slides.album.create")
        }
        .photosPicker(isPresented: $adding, selection: $picked, maxSelectionCount: room, matching: .images)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await add(items) }
        }
        .task { await add(first) }
        .interactiveDismissDisabled(model.busy)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("slides.album")
    }

    /// A labelled pick-one row: the system menu picker, its value trailing.
    private func choice<Value: Hashable>(_ title: LocalizedStringKey, id: String, selection: Binding<Value>, all: [Value],
                                         words: @escaping (Value) -> String) -> some View {
        HStack(spacing: SenkoSpace.s12) {
            Text(title).senkoType(.body).foregroundStyle(SenkoColor.ink)
            Spacer(minLength: SenkoSpace.s8)
            Picker(title, selection: selection) {
                ForEach(all, id: \.self) { Text(verbatim: words($0)).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityIdentifier(id)
        }
        .frame(minHeight: SenkoControl.hitArea)
    }

    /// Reads and re-encodes the picked photos one at a time, off the main thread, and takes as many as the limits allow.
    private func add(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        loading = true
        defer { loading = false }
        for item in items {
            guard photos.count < SlideAlbum.maxPhotos else { leftOut = true; break }
            guard let raw = try? await item.loadTransferable(type: Data.self),
                  let jpeg = await Task.detached(priority: .userInitiated, operation: { SlidesAlbumEncoder.jpeg(raw) }).value else {
                leftOut = true
                continue
            }
            guard SlideAlbum.admitted([jpeg.count], count: photos.count, bytes: photos.reduce(0) { $0 + $1.data.count }) == 1 else {
                leftOut = true
                break
            }
            photos.append(SlideAlbum.Photo(name: SlidesAlbumEncoder.name(photos.count), data: jpeg))
        }
    }

    private func create() {
        let params = SlideAlbum.params(photos, options)
        Task {
            switch await SlidesOneShot.run(busy: model.busy, error: { model.error }, { await model.command("insert.photoAlbum", params) }) {
            case .skipped: break
            case .succeeded: dismiss()
            case .failed(let message): failure = message
            }
        }
    }
}

/// A picked photo as the album sends it: a JPEG no larger than SlideAlbum.maxSide on its long side.
enum SlidesAlbumEncoder {
    /// `data` decoded, scaled down when it is larger and written as a JPEG; nil for bytes that aren't a picture.
    static func jpeg(_ data: Data) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let size = SlideAlbum.size(fitting: pixels)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let drawn = UIGraphicsImageRenderer(size: size, format: format).image { context in
            // style: exception (Document and canvas content: the white a JPEG puts behind a see-through photo)
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return drawn.jpegData(compressionQuality: SlideAlbum.quality)
    }

    /// The photo's file name in the album; the engine's captions show it without the extension.
    static func name(_ index: Int) -> String { AppLocalized("Photo \(index + 1)") + ".jpg" }
}
