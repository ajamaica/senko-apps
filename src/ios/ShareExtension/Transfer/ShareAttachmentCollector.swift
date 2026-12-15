import ImageIO
import UIKit
import UniformTypeIdentifiers
import os

@MainActor
final class ShareViewModel {
    /// Where the shared items are going. A chat takes images as JPEG, under names made unique; an editor
    /// ("Open in Senko") and Senko's Files ("Save to Senko Files") take every file as it is.
    enum Mode: Equatable {
        case chat, open
        /// One "Save to Senko Files" share; its files wait for the app in a folder of this name.
        case save(batch: String)
    }

    /// What marks a staged file's name as unique, ahead of the name it had: "shared-1A2B3C4D_".
    static let prefixLength = "shared-".count + 8 + 1

    private let mode: Mode
    private var staged: [PendingShare.Item] = []
    /// How many items the other app shared, and how many of them Save put in the inbox.
    private(set) var sharedCount = 0
    private(set) var savedCount = 0
    private let log = Logger(subsystem: "com.usesenko.app", category: "ShareAttachments")

    init(mode: Mode = .chat) { self.mode = mode }

    func processExtensionItems(_ extensionItems: [NSExtensionItem]) async {
        for item in extensionItems {
            for provider in item.attachments ?? [] {
                sharedCount += 1
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = await value(provider, type: .url) as? URL {
                        if url.isFileURL { collectFile(url) } else { collectLink(url) }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    let loaded = await value(provider, type: .plainText)
                    if let text = loaded as? String { collectText(text) }
                    else if let data = loaded as? Data, let text = String(data: data, encoding: .utf8) { collectText(text) }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if mode != .chat {
                        // The file itself when there is one: an editor and Files want the original, not a JPEG of it.
                        let loaded = await value(provider, type: .image)
                        if let url = loaded as? URL { collectFile(url) }
                        else if let data = loaded as? Data { collectImageData(data) }
                        else if let image = loaded as? UIImage { collectImage(image) }
                    } else if provider.canLoadObject(ofClass: UIImage.self) {
                        let image: UIImage? = await withCheckedContinuation { continuation in
                            _ = provider.loadObject(ofClass: UIImage.self) { image, _ in
                                continuation.resume(returning: image as? UIImage)
                            }
                        }
                        if let image { collectImage(image) }
                    } else {
                        let loaded = await value(provider, type: .image)
                        if let image = loaded as? UIImage { collectImage(image) }
                        else if let data = loaded as? Data, let image = UIImage(data: data) { collectImage(image) }
                        else if let url = loaded as? URL { collectImageFile(url) }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                    if let url = await value(provider, type: .movie) as? URL {
                        if mode == .chat {
                            let suffix = url.pathExtension.isEmpty ? "mov" : url.pathExtension
                            collect(SharedContainerStore.stageAttachment(copying: url, fileName: "shared-video-\(nonce()).\(suffix)"))
                        } else {
                            collectFile(url)
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.item.identifier) {
                    if let url = await value(provider, type: .item) as? URL { collectFile(url) }
                }
            }
        }
    }

    /// Hands the items to the app (`action` says which row sent them); for Save, whether anything was saved.
    func save(action: PendingShare.Action? = nil, leading: [PendingShare.Item] = []) -> Bool {
        if case .save = mode { return savedCount > 0 }
        return SharedContainerStore.commitPendingShare(leading + staged, action: action)
    }

    private func value(_ provider: NSItemProvider, type: UTType) async -> NSSecureCoding? {
        let logger = log
        return await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, error in
                if let error { logger.error("Shared item could not load: \(error.localizedDescription, privacy: .public)") }
                continuation.resume(returning: item)
            }
        }
    }
    private func collect(_ item: PendingShare.Item?) {
        if let item { staged.append(item) }
    }
    private func nonce() -> String { String(UUID().uuidString.prefix(8)) }

    private func collectText(_ text: String) {
        guard case .save(let batch) = mode else { return collect(SharedContainerStore.stageText(text)) }
        let name = String(localized: "Shared text") + ".txt"
        if SharedContainerStore.stageSavedFile(Data(text.utf8), fileName: name, batch: batch) { savedCount += 1 }
    }

    /// A web address: text for a chat or the browser; in Files, a link file any system reads.
    private func collectLink(_ url: URL) {
        guard case .save(let batch) = mode else { return collect(.init(kind: .inlineText, value: url.absoluteString)) }
        let host = (url.host ?? "").replacingOccurrences(of: "/", with: "-")
        let name = (host.isEmpty ? String(localized: "Link") : host) + ".url"
        let body = "[InternetShortcut]\r\nURL=\(url.absoluteString)\r\n"
        if SharedContainerStore.stageSavedFile(Data(body.utf8), fileName: name, batch: batch) { savedCount += 1 }
    }

    private func collectFile(_ url: URL) {
        switch mode {
        case .chat:
            if ["jpg", "jpeg", "png", "gif", "webp", "heic"].contains(url.pathExtension.lowercased()), collectImageFile(url) { return }
            collect(SharedContainerStore.stageAttachment(copying: url, fileName: "shared-\(nonce())_\(url.lastPathComponent)"))
        case .open:
            collect(SharedContainerStore.stageAttachment(copying: url, fileName: "shared-\(nonce())_\(url.lastPathComponent)"))
        case .save(let batch):
            if SharedContainerStore.stageSavedFile(copying: url, fileName: url.lastPathComponent, batch: batch) { savedCount += 1 }
        }
    }
    /// An image handed over as bytes, for an editor or Files: the bytes as they came (a JPEG stays a JPEG, with its
    /// metadata; an animation keeps its frames), under the extension of the format they are in.
    private func collectImageData(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              let suffix = UTType(identifier)?.preferredFilenameExtension else {
            // Not a format ImageIO names: a PNG of what UIKit can draw from it, if anything.
            if let image = UIImage(data: data) { collectImage(image) }
            return
        }
        let name = String(localized: "Image") + "." + suffix
        switch mode {
        case .chat: if let image = UIImage(data: data) { collectImage(image) }
        case .open: collect(SharedContainerStore.stageAttachment(data, fileName: "shared-\(nonce())_\(name)"))
        case .save(let batch):
            if SharedContainerStore.stageSavedFile(data, fileName: name, batch: batch) { savedCount += 1 }
        }
    }
    @discardableResult
    private func collectImageFile(_ url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return false }
        return collectImage(image)
    }
    @discardableResult
    private func collectImage(_ image: UIImage) -> Bool {
        switch mode {
        case .chat:
            guard let jpeg = image.jpegData(compressionQuality: 0.85) else { return false }
            let item = SharedContainerStore.stageAttachment(jpeg, fileName: "shared-image-\(nonce()).jpg")
            collect(item)
            return item != nil
        case .open:
            // An image with no file behind it (a screenshot's preview): PNG keeps every pixel for the editor.
            guard let png = image.pngData() else { return false }
            let item = SharedContainerStore.stageAttachment(png, fileName: "shared-\(nonce())_\(String(localized: "Image")).png")
            collect(item)
            return item != nil
        case .save(let batch):
            guard let png = image.pngData(),
                  SharedContainerStore.stageSavedFile(png, fileName: String(localized: "Image") + ".png", batch: batch) else { return false }
            savedCount += 1
            return true
        }
    }
}
