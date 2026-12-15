import SwiftUI
import AVFoundation

struct AsyncImageTile: View {
    let meta: AttachmentMeta
    let tileSize: CGFloat
    let onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            ChatAttachmentThumbnail(source: meta.senkoURL, localFile: nil, size: tileSize, video: false).id(meta.id)
        }.buttonStyle(.plain)
    }
}

struct AsyncVideoTile: View {
    let meta: AttachmentMeta
    let tileSize: CGFloat
    @Environment(\.openURL) private var openURL
    var body: some View {
        Button {
            if let url = URL(string: meta.senkoURL) { openURL(url) }
        } label: {
            ChatAttachmentThumbnail(source: meta.senkoURL, localFile: nil, size: tileSize, video: true).id(meta.id)
        }.buttonStyle(.plain)
    }
}

struct AsyncCacheURLImageTile: View {
    let cacheURL: URL
    let tileSize: CGFloat
    var body: some View {
        ChatAttachmentThumbnail(source: cacheURL.path, localFile: cacheURL, size: tileSize, video: false)
    }
}

private struct ChatAttachmentThumbnail: View {
    let source: String
    let localFile: URL?
    let size: CGFloat
    let video: Bool
    @State private var loaded: (key: String, image: UIImage)?
    /// The chat that shows this tile. Views hosted outside the SwiftUI tree get no environment
    /// value, so they keep the chat that was active when they were made.
    @Environment(\.chatSessionId) private var chatSessionId
    @State private var fallbackSessionID: String?
    private var sessionID: String? { chatSessionId ?? fallbackSessionID }

    init(source: String, localFile: URL?, size: CGFloat, video: Bool) {
        self.source = source; self.localFile = localFile; self.size = size; self.video = video
        _fallbackSessionID = State(wrappedValue: AIChatViewModel.activeSessionId)
    }

    var body: some View {
        let request = ChatAttachmentLoadRequest(source: source, localFile: localFile, video: video, sessionID: sessionID)
        let identity = request.cacheKey
        let image = loaded?.key == identity ? loaded?.image : NativeMediaImageCache.shared.image(for: identity)
        ZStack(alignment: .bottomLeading) {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else {
                // style: exception (Camera and media overlays: photo and video tiles in messages)
                RoundedRectangle(cornerRadius: 8).fill(ChatColors.secondaryBg)
                // style: exception (Camera and media overlays: photo and video tiles in messages)
                Image(systemName: video ? "film" : "photo").font(.system(size: 22)).foregroundStyle(ChatColors.secondaryText.opacity(0.5))
                    .frame(width: size, height: size)
            }
            if video {
                // style: exception (Camera and media overlays: the play mark on a video tile)
                Image(systemName: "play.fill").font(.system(size: 10, weight: .semibold))
                    // style: exception (Camera and media overlays: white on black over the video tile)
                    .foregroundStyle(.white).padding(4).background(.black.opacity(0.5), in: Circle()).padding(4)
            }
        }
        .frame(width: size, height: size).clipped()
        // style: exception (Camera and media overlays: photo and video tiles in messages)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        // style: exception (Camera and media overlays: photo and video tiles in messages)
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.black.opacity(image != nil && localFile == nil ? 0.08 : 0), lineWidth: 0.5))
        // style: exception (Camera and media overlays: photo and video tiles in messages)
        .shadow(color: .black.opacity(image != nil && localFile == nil ? 0.08 : 0), radius: 2, y: 1)
        .task(id: request) {
            if let hit = NativeMediaImageCache.shared.image(for: identity) { loaded = (identity, hit); return }
            let result = await Task.detached(priority: .utility) { request.decode() }.value
            guard !Task.isCancelled, let result else { return }
            NativeMediaImageCache.shared.set(result, for: identity)
            loaded = (identity, result)
        }
    }
}

/// Captured during the view update, before background work can observe another
/// chat's active session. The file path also separates equal-size/equal-mtime
/// attachments in different chats.
struct ChatAttachmentLoadRequest: Hashable, Sendable {
    let fileURL: URL?
    let cacheKey: String
    let video: Bool

    init(source: String, localFile: URL?, video: Bool, sessionID: String? = AIChatViewModel.activeSessionId) {
        self.video = video
        let resolved = localFile ?? URL(string: source).flatMap { resolveSenkoFileURLCached(url: $0, sessionID: sessionID) }
        fileURL = resolved
        let stamp = localFile == nil ? resolved.flatMap(chatFileFingerprint) : nil
        cacheKey = "attachment-\(video ? "video" : "image"):\(source)|\(resolved?.absoluteString ?? "missing")|\(stamp ?? "")"
    }

    func decode() -> UIImage? {
        guard let fileURL else { return nil }
        if video {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: fileURL))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 256, height: 256)
            guard let frame = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
            return UIImage(cgImage: frame)
        }
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return downsampleImage(data: data, maxPixelSize: 256)
    }
}

struct SenkoURLAction {
    let handle: (URL) -> OpenURLAction.Result

    func callAsFunction(_ url: URL) -> OpenURLAction.Result { handle(url) }
}
private struct ChatFileURLActionKey: EnvironmentKey {
    static let defaultValue = SenkoURLAction { _ in .systemAction }
}
/// Whether the chat a row belongs to gates its links (`AIChatViewModel.linksGated`): a Code project's conversation, or
/// one whose kind isn't known yet (failing closed). Read when a link is used, never when a view is built, so a row built
/// before the kind was known acts as the chat now is. Its text views then act only on http(s) links (ChatTextLinks).
/// Anything outside a chat row keeps the system's link handling.
struct ChatLinksGate {
    let isGated: @MainActor () -> Bool
    @MainActor func callAsFunction() -> Bool { isGated() }
}
private struct ChatLinksGatedKey: EnvironmentKey {
    static let defaultValue = ChatLinksGate { false }
}
extension EnvironmentValues {
    var chatLinksGated: ChatLinksGate {
        get { self[ChatLinksGatedKey.self] }
        set { self[ChatLinksGatedKey.self] = newValue }
    }
    var openSenkoURL: SenkoURLAction {
        get { self[ChatFileURLActionKey.self] }
        set { self[ChatFileURLActionKey.self] = newValue }
    }
}
struct SenkoOpenURLHandler: ViewModifier {
    @Environment(\.openSenkoURL) private var action
    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { action($0) })
    }
}
extension URL: @retroactive Identifiable { public var id: String { absoluteString } }
