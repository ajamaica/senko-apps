import SwiftUI

/// The sent message's tile grid. The height estimator uses the same numbers
/// (row width − 32 − 60 available), so a change here changes both together.
enum UserAttachmentTileMetrics {
    static let tile: CGFloat = 64
    static let gap: CGFloat = 6
    /// Between the tiles and the text bubble.
    static let vStackSpacing: CGFloat = 6

    static func tilesPerRow(availableWidth: CGFloat) -> Int {
        guard availableWidth.isFinite else { return availableWidth.isNaN ? 1 : 1_000 }
        let fitting = ((availableWidth + gap) / (tile + gap)).rounded(.down)
        return max(1, Int(min(max(fitting, 0), 1_000)))
    }

    static func blockHeight(count: Int, availableWidth: CGFloat) -> CGFloat {
        guard count > 0 else { return 0 }
        let perRow = tilesPerRow(availableWidth: availableWidth)
        let rows = CGFloat((count + perRow - 1) / perRow)
        return rows * tile + (rows - 1) * gap + vStackSpacing
    }
}

/// A sent message's attachments above its bubble, in their original order.
/// Everything resolves in the message's own chat (`\.chatSessionId`), or the
/// active chat where no chat is set (tests, previews).
struct UserAttachmentList: View {
    let attachments: [AttachmentMeta]
    @Environment(\.chatSessionId) private var chatSessionId
    @Environment(\.openImageGallery) private var openImageGallery

    private var sessionID: String? { chatSessionId ?? AIChatViewModel.activeSessionId }

    var body: some View {
        AttachmentTileFlow(edge: .trailing, spacing: UserAttachmentTileMetrics.gap,
                           lineSpacing: UserAttachmentTileMetrics.gap, fillsWidth: false) {
            ForEach(attachments) { meta in
                tile(meta)
            }
        }
    }

    @ViewBuilder
    private func tile(_ meta: AttachmentMeta) -> some View {
        if meta.isImage {
            AsyncImageTile(meta: meta, tileSize: UserAttachmentTileMetrics.tile) { openGallery(at: meta) }
                .accessibilityLabel(Text(verbatim: meta.fileName))
        } else if meta.isVideo {
            AsyncVideoTile(meta: meta, tileSize: UserAttachmentTileMetrics.tile)
                .accessibilityLabel(Text(verbatim: meta.fileName))
        } else {
            SentFileTile(meta: meta, sessionID: sessionID)
        }
    }

    /// The gallery over this message's images, from the tapped one. The chat is
    /// fixed when it opens, so paging stays in it if the active chat changes.
    private func openGallery(at meta: AttachmentMeta) {
        let session = sessionID
        let images = attachments.filter(\.isImage)
        let items = images.map { image in
            let key = senkoMediaCacheKey(for: image.senkoURL, sessionID: session)
            return GalleryItem(id: key, title: image.fileName) {
                await SentAttachmentGallery.page(source: image.senkoURL, key: key, sessionID: session)
            }
        }
        let start = images.firstIndex { $0.senkoURL == meta.senkoURL } ?? 0
        openImageGallery(GalleryPresentation(items: items, startIndex: start))
    }
}

/// One gallery page: cached under `gallery:<key>`, otherwise read from the
/// chat's file and downsampled to 2048 px off the main thread.
@MainActor
enum SentAttachmentGallery {
    static func page(source: String, key: String, sessionID: String?) async -> UIImage? {
        let cacheKey = "gallery:\(key)"
        if let hit = NativeMediaImageCache.shared.image(for: cacheKey) { return hit }
        guard let url = URL(string: source), let file = resolveSenkoFileURLCached(url: url, sessionID: sessionID) else {
            return nil
        }
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: file) else { return nil }
            return downsampleImageData(data, maxPixelSize: 2048)
        }.value
        if let image { NativeMediaImageCache.shared.set(image, for: cacheKey) }
        return image
    }
}

/// A sent message's attachments that are files on this phone rather than chat links: a group chat's, which it reads
/// from its server. The tiles, their order and their spacing are `UserAttachmentList`'s; the owner says what a tap opens.
struct SentLocalAttachment: Identifiable, Equatable {
    let id: String
    let fileName: String
    let kind: InputAttachment.Kind
    /// Nil until the file is on this phone.
    let file: URL?
}

struct SentLocalAttachmentList: View {
    let attachments: [SentLocalAttachment]
    /// Trailing under the person's own message, leading under someone else's.
    var edge: AttachmentTileFlow.Edge = .trailing
    let open: (SentLocalAttachment) -> Void

    var body: some View {
        AttachmentTileFlow(edge: edge, spacing: UserAttachmentTileMetrics.gap,
                           lineSpacing: UserAttachmentTileMetrics.gap, fillsWidth: false) {
            ForEach(attachments) { attachment in
                Group {
                    if attachment.kind == .document {
                        Button { open(attachment) } label: { SentFileTileLabel(fileName: attachment.fileName) }
                            .buttonStyle(.plain)
                    } else {
                        SentLocalMediaTile(id: attachment.id, file: attachment.file, tileSize: UserAttachmentTileMetrics.tile,
                                           video: attachment.kind == .video) { open(attachment) }
                    }
                }
                .accessibilityLabel(Text(verbatim: attachment.fileName))
            }
        }
    }
}

/// A sent file's tile: its icon over its name.
struct SentFileTileLabel: View {
    let fileName: String

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: AttachmentFileIcon.symbol(forFileName: fileName))
                // style: exception (Chat content: attachment tiles in a sent message)
                .font(.system(size: 20))
                .foregroundStyle(ChatColors.secondaryText)
                .frame(maxHeight: .infinity, alignment: .bottom)
            Text(verbatim: fileName)
                // style: exception (Chat content: attachment tiles in a sent message)
                .font(.system(size: 9))
                .foregroundStyle(ChatColors.primaryText)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        .frame(width: UserAttachmentTileMetrics.tile, height: UserAttachmentTileMetrics.tile)
        // style: exception (Chat content: attachment tiles in a sent message)
        .background(ChatColors.secondaryBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        // style: exception (Chat content: attachment tiles in a sent message)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// A sent file: its icon over its name. A tap opens its link; an HTML page can
/// also be added to the Home Screen.
private struct SentFileTile: View {
    let meta: AttachmentMeta
    let sessionID: String?
    @Environment(\.openURL) private var openURL
    @State private var homeScreenPage: URL?

    private var isPage: Bool { ["html", "htm"].contains((meta.fileName as NSString).pathExtension.lowercased()) }

    var body: some View {
        Button {
            if let url = URL(string: meta.senkoURL) { openURL(url) }
        } label: {
            SentFileTileLabel(fileName: meta.fileName)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: meta.fileName))
        .modifier(AddPageToHomeScreenMenu(enabled: isPage, add: addToHomeScreen))
        .sheet(item: $homeScreenPage) { page in
            WebAppAddToHomeSheet(htmlURL: page, sourceSessionId: sessionID)
        }
    }

    /// Only a page that exists in this chat opens the sheet.
    private func addToHomeScreen() {
        guard let url = URL(string: meta.senkoURL),
              let page = resolveSenkoFileURLCached(url: url, sessionID: sessionID) else { return }
        homeScreenPage = page
    }
}

private struct AddPageToHomeScreenMenu: ViewModifier {
    let enabled: Bool
    let add: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.contextMenu {
                Button(action: add) {
                    Label("Add to Home Screen", systemImage: "rectangle.stack.badge.plus")
                }
            }
        } else {
            content
        }
    }
}

/// A queued message's attachments, dimmed until the queue sends them.
struct QueuedAttachmentPreview: View {
    let attachments: [InputAttachment]

    var body: some View {
        AttachmentTileFlow(edge: .trailing, spacing: UserAttachmentTileMetrics.gap,
                           lineSpacing: UserAttachmentTileMetrics.gap, fillsWidth: false) {
            ForEach(attachments, id: \.id) { attachment in
                Group {
                    if attachment.kind == .image {
                        AsyncCacheURLImageTile(cacheURL: attachment.cacheURL, tileSize: UserAttachmentTileMetrics.tile)
                            .accessibilityLabel(Text(verbatim: attachment.fileName))
                    } else {
                        QueuedFileTile(attachment: attachment)
                    }
                }
                .opacity(0.7)
            }
        }
    }
}

private struct QueuedFileTile: View {
    let attachment: InputAttachment

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: attachment.kind == .video ? "film" : AttachmentFileIcon.symbol(forFileName: attachment.fileName))
                // style: exception (Chat content: attachment tiles in a sent message)
                .font(.title3)
                .foregroundStyle(SenkoColor.secondary)
            Text(verbatim: attachment.fileName)
                // style: exception (Chat content: attachment tiles in a sent message)
                .font(.system(size: 8))
                .foregroundStyle(ChatColors.primaryText)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(4)
        // The tile is a fixed square; its icon stops growing before it would overflow.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(width: UserAttachmentTileMetrics.tile, height: UserAttachmentTileMetrics.tile)
        // style: exception (Chat content: attachment tiles in a sent message)
        .background(ChatColors.secondaryBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
