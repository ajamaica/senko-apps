import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The tallest attachment grid measured; the composer strip sizes itself from it.
struct AttachmentGridHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// The composer's attachment chips: one per attachment by its load state,
/// then a placeholder per video still importing. Chips reorder by drag.
struct InputAttachmentGridView: View {
    let attachments: [InputAttachment]
    let loadingVideoCount: Int
    let onRemove: (InputAttachment) -> Void
    let onMove: ((UUID, UUID) -> Void)?

    @StateObject private var drag = ChipDragState()
    @State private var preview: ComposerAttachmentPreviewItem?
    @Environment(\.senkoReduceMotion) private var reduceMotion

    init(attachments: [InputAttachment], loadingVideoCount: Int = 0,
         onRemove: @escaping (InputAttachment) -> Void, onMove: ((UUID, UUID) -> Void)? = nil) {
        self.attachments = attachments
        self.loadingVideoCount = loadingVideoCount
        self.onRemove = onRemove
        self.onMove = onMove
    }

    var body: some View {
        AttachmentTileFlow(edge: .leading, spacing: 8, lineSpacing: 8, fillsWidth: true) {
            ForEach(attachments, id: \.id) { attachment in
                chip(attachment)
                    .senkoRowTransition()
            }
            ForEach(0..<max(0, loadingVideoCount), id: \.self) { _ in
                ComposerImportingVideoTile()
            }
        }
        .padding(.horizontal, 16)
        // Room for the remove badges that overhang the top edge.
        .padding(.top, 6)
        // A chip drag that leaves the grid, or ends anywhere in it, is over.
        .onDrop(of: [ChipDragState.type], delegate: ChipDragEnd(state: drag))
        .onDisappear { drag.end() }
        .sheet(item: $preview) { ComposerAttachmentPreview(item: $0) }
    }

    @ViewBuilder
    private func chip(_ attachment: InputAttachment) -> some View {
        switch attachment.loadState {
        case .loading:
            ComposerLoadingChip()
        case .failed:
            ComposerFailedChip(name: attachment.fileName) { remove(attachment) }
        case .ready:
            reorderable(ComposerReadyChip(attachment: attachment,
                                          onTap: { preview = ComposerAttachmentPreviewItem(attachment) },
                                          onRemove: { remove(attachment) }),
                        id: attachment.id)
        }
    }

    private func remove(_ attachment: InputAttachment) {
        withSenkoRowChange(reduceMotion: reduceMotion) { onRemove(attachment) }
    }

    @ViewBuilder
    private func reorderable(_ chip: some View, id: UUID) -> some View {
        if let onMove {
            let _ = drag.onMove = onMove
            chip
                .opacity(drag.dragging == id ? 0.4 : 1)
                .onDrag {
                    drag.begin(id)
                    return ChipDragState.provider(for: id)
                }
                .onDrop(of: [ChipDragState.type], delegate: ChipReorderDrop(target: id, state: drag))
        } else {
            chip
        }
    }
}

/// The chip being dragged to reorder. Only drags carrying the chip type (made
/// by this process, visible to it alone) take part.
@MainActor
final class ChipDragState: ObservableObject {
    static let type = UTType(importedAs: ComposerChipDrag.typeIdentifier)

    @Published var dragging: UUID?
    var onMove: ((UUID, UUID) -> Void)?
    /// Bumped whenever a drag ends or leaves the grid; a late callback from before is ignored.
    private(set) var generation = 0

    /// A new drag: callbacks from any earlier one no longer apply.
    func begin(_ id: UUID) {
        generation &+= 1
        dragging = id
    }

    /// The drag left the grid, was dropped, or the grid went away.
    func end() {
        dragging = nil
        generation &+= 1
    }

    /// A drag re-entering the grid, recognised from its item once that loads:
    /// applied only if no end or exit happened in between.
    func recover(_ id: UUID, to target: UUID, generation started: Int) {
        guard started == generation else { return }
        move(id, to: target)
    }

    /// The chip's id as text (as before) and under the private chip type.
    static func provider(for id: UUID) -> NSItemProvider {
        let provider = NSItemProvider(object: id.uuidString as NSString)
        provider.registerDataRepresentation(forTypeIdentifier: ComposerChipDrag.typeIdentifier, visibility: .ownProcess) { done in
            done(Data(id.uuidString.utf8), nil)
            return nil
        }
        return provider
    }

    func move(_ from: UUID, to target: UUID) {
        dragging = from
        guard from != target else { return }
        onMove?(from, target)
    }
}

/// Moves the dragged chip to where the drag enters, so the order updates live.
/// A drag that re-enters after leaving the grid is recognised from its own item.
private struct ChipReorderDrop: DropDelegate {
    let target: UUID
    let state: ChipDragState

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [ChipDragState.type]) }

    func dropEntered(info: DropInfo) {
        if let from = state.dragging {
            state.move(from, to: target)
            return
        }
        guard let provider = info.itemProviders(for: [ChipDragState.type]).first else { return }
        let target = target
        let state = state
        let generation = state.generation
        _ = provider.loadDataRepresentation(forTypeIdentifier: ComposerChipDrag.typeIdentifier) { data, _ in
            guard let data, let id = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { return }
            Task { @MainActor in state.recover(id, to: target, generation: generation) }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        state.end()
        return true
    }
}

/// Ends a chip drag that leaves the grid or is dropped between chips.
private struct ChipDragEnd: DropDelegate {
    let state: ChipDragState

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [ChipDragState.type]) }
    func dropExited(info: DropInfo) { state.end() }

    func performDrop(info: DropInfo) -> Bool {
        state.end()
        return true
    }
}

// MARK: - Chips

private enum ComposerChipStyle {
    static let side: CGFloat = 64
    // style: exception (Chat content: the composer's attachment tiles)
    static let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
}

/// A photo or video still being prepared: a spinner, no remove (it resolves on its own).
// style: exception (Chat content: the composer's attachment tiles)
private struct ComposerLoadingChip: View {
    var body: some View {
        // style: exception (Chat content: the composer's attachment tiles)
        ProgressView()
            .controlSize(.small)
            .frame(width: ComposerChipStyle.side, height: ComposerChipStyle.side)
            .background(ChatColors.secondaryBg, in: ComposerChipStyle.shape)
            // style: exception (Chat content: the composer's attachment tiles)
            .overlay(ComposerChipStyle.shape.strokeBorder(SenkoColor.line, lineWidth: 1))
            .accessibilityLabel(Text("Loading…"))
    }
}

/// A video import placeholder, captioned.
private struct ComposerImportingVideoTile: View {
    var body: some View {
        VStack(spacing: 4) {
            // style: exception (Chat content: the composer's attachment tiles)
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
            Text("Loading…")
                // style: exception (Chat content: the composer's attachment tiles)
                .font(.system(size: 9))
                .foregroundStyle(ChatColors.secondaryText)
                .lineLimit(1)
                // style: exception (Chat content: the attachment tile's loading word shrinks to fit the fixed composer tile)
                .minimumScaleFactor(0.7)
        }
        .frame(width: ComposerChipStyle.side, height: ComposerChipStyle.side)
        .background(ChatColors.secondaryBg, in: ComposerChipStyle.shape)
        // style: exception (Chat content: the composer's attachment tiles)
        .overlay(ComposerChipStyle.shape.strokeBorder(SenkoColor.line, lineWidth: 1))
    }
}

/// A file that couldn't be prepared. Only this chip goes when removed.
// style: exception (Chat content: the composer's attachment tiles)
private struct ComposerFailedChip: View {
    let name: String
    let onRemove: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
                // style: exception (Chat content: the composer's attachment tiles)
                .font(.system(size: 18))
                .foregroundStyle(SenkoColor.ember)
                .accessibilityHidden(true)
            Text("Failed")
                // style: exception (Chat content: the composer's attachment tiles)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(ChatColors.secondaryText)
                .lineLimit(1)
                // style: exception (Chat content: the attachment tile's failure word shrinks to fit the fixed composer tile)
                .minimumScaleFactor(0.7)
        }
        .frame(width: ComposerChipStyle.side, height: ComposerChipStyle.side)
        .background(ChatColors.secondaryBg, in: ComposerChipStyle.shape)
        // style: exception (Chat content: the composer's attachment tiles)
        .overlay(ComposerChipStyle.shape.strokeBorder(SenkoColor.ember.opacity(0.5), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(verbatim: name))
        .overlay(alignment: .topTrailing) {
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    // style: exception (Chat content: the composer's attachment tiles)
                    .font(.system(size: 18))
                    .symbolRenderingMode(.palette)
                    // style: exception (Chat content: the composer's attachment tiles)
                    .foregroundStyle(.white, SenkoColor.ember)
                    // style: exception (Chat content: the composer's attachment tiles)
                    .shadow(color: .black.opacity(0.3), radius: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Remove"))
            .offset(x: 4, y: -4)
        }
        .fixedSize()
    }
}

/// A prepared attachment, drawn by the composer's shared tile: its thumbnail
/// (images and videos, once loaded) or its file icon over its name.
// style: exception (Chat content: the composer's attachment tiles)
private struct ComposerReadyChip: View {
    let attachment: InputAttachment
    let onTap: () -> Void
    let onRemove: () -> Void
    @State private var thumbnail: UIImage?
    @State private var thumbnailFailed = false

    init(attachment: InputAttachment, onTap: @escaping () -> Void, onRemove: @escaping () -> Void) {
        self.attachment = attachment
        self.onTap = onTap
        self.onRemove = onRemove
        _thumbnail = State(initialValue: ComposerThumbnails.cached(attachment.cacheURL, video: attachment.kind == .video))
    }

    private var hasThumbnail: Bool { attachment.kind == .image || attachment.kind == .video }

    private var content: ComposerAttachmentTile.Content {
        if hasThumbnail, !thumbnailFailed {
            return .image(thumbnail, isVideo: attachment.kind == .video)
        }
        return .file(name: attachment.fileName,
                     systemImage: AttachmentFileIcon.symbol(forExtension: attachment.cacheURL.pathExtension))
    }

    var body: some View {
        ComposerAttachmentTile(content: content, removeLabel: Text("Remove \(attachment.fileName)"),
                               onTap: onTap, onRemove: onRemove)
            .task(id: attachment.cacheURL) {
                guard hasThumbnail, thumbnail == nil else { return }
                let video = attachment.kind == .video
                let image = await ComposerThumbnails.load(attachment.cacheURL, video: video)
                // A chip removed or scrolled away mid-load publishes nothing.
                guard !Task.isCancelled else { return }
                if let image { thumbnail = image } else { thumbnailFailed = true }
            }
    }
}

/// Thumbnails for the composer's chips, kept in `SenkoMediaCache` under the cached file's path.
enum ComposerThumbnails {
    static let maxPixelSize: CGFloat = 256

    @MainActor static func cached(_ url: URL, video: Bool) -> UIImage? {
        video ? SenkoMediaCache.shared.thumbnail(for: url.path) : SenkoMediaCache.shared.image(for: url.path)
    }

    /// Made off the main thread; the cache is filled on the main thread.
    @MainActor static func load(_ url: URL, video: Bool) async -> UIImage? {
        if let hit = cached(url, video: video) { return hit }
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            if video { return await videoFrame(url) }
            return imageThumbnail(url)
        }.value
        if let image {
            if video { SenkoMediaCache.shared.setThumbnail(image, for: url.path) }
            else { SenkoMediaCache.shared.setImage(image, for: url.path) }
        }
        return image
    }

    /// Read streamed from the file, so a very large pick is never loaded whole;
    /// a format ImageIO can't thumbnail is decoded in full, then shrunk.
    nonisolated static func imageThumbnail(_ url: URL) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        if let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceShouldCacheImmediately: true,
                           kCGImageSourceThumbnailMaxPixelSize: maxPixelSize] as CFDictionary
            if let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) { return UIImage(cgImage: image) }
        }
        guard let full = UIImage(contentsOfFile: url.path) else { return nil }
        let scale = min(1, maxPixelSize / max(full.size.width * full.scale, full.size.height * full.scale, 1))
        return full.preparingThumbnail(of: CGSize(width: full.size.width * scale, height: full.size.height * scale)) ?? full
    }

    /// The first frame, upright, at most 256 × 256.
    nonisolated static func videoFrame(_ url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        guard let frame = try? await generator.image(at: .zero) else { return nil }
        return UIImage(cgImage: frame.image)
    }
}

// MARK: - Preview

private struct ComposerAttachmentPreviewItem: Identifiable {
    let id = UUID()
    let url: URL
    let title: String

    init(_ attachment: InputAttachment) {
        url = attachment.cacheURL
        title = attachment.fileName
    }
}

/// Quick Look of a chip's cached file, titled with its name.
private struct ComposerAttachmentPreview: View {
    let item: ComposerAttachmentPreviewItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            OfficePreview(url: item.url)
                .ignoresSafeArea(edges: .bottom)
                .senkoNavigationTitle(Text(verbatim: item.title))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { dismiss() } label: {
                            Label("Done", systemImage: "checkmark")
                                .labelStyle(.titleAndIcon)
                        }
                    }
                }
        }
    }
}
