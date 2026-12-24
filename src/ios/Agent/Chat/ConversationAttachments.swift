import Foundation
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Reconstructed from the frozen native contract in docs/cleanroom/ios/.
extension AIChatViewModel {
    func addImageAttachment(_ image: UIImage, originalDate: Date? = nil) {
        guard let bytes = ImageReencoder.camera(image, maxEdge: 2560, quality: 0.82) else { return }
        let name = AttachmentWorkspace.generatedName("photo", extension: "jpg")
        guard let url = try? AttachmentWorkspace.write(bytes, named: name, date: originalDate) else { return }
        attachments.append(InputAttachment(fileName: name, cacheURL: url, kind: .image))
    }

    func addLoadingPlaceholders(kinds: [InputAttachment.Kind]) -> [UUID] {
        let pending = kinds.map { InputAttachment.loadingPlaceholder(id: UUID(), kind: $0) }
        attachments.append(contentsOf: pending)
        return pending.map(\.id)
    }

    func addPickedMedia(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let kinds: [InputAttachment.Kind] = items.map { item in
            item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) ? .video : .image
        }
        let identifiers = addLoadingPlaceholders(kinds: kinds)
        for index in items.indices {
            let item = items[index], identifier = identifiers[index], kind = kinds[index]
            Task { [weak self] in
                guard let self else { return }
                let date = item.itemIdentifier.flatMap {
                    PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject?.creationDate
                }
                do {
                    if kind == .video {
                        guard let movie = try await item.loadTransferable(type: AttachmentMovieTransfer.self) else {
                            self.markPlaceholderFailed(id: identifier)
                            return
                        }
                        defer { try? FileManager.default.removeItem(at: movie.url) }
                        self.finalizeVideoPlaceholder(id: identifier, from: movie.url, originalDate: date)
                    } else {
                        guard let bytes = try await item.loadTransferable(type: Data.self) else {
                            self.markPlaceholderFailed(id: identifier)
                            return
                        }
                        let ext = item.supportedContentTypes.first(where: { $0.conforms(to: .image) })?.preferredFilenameExtension
                        self.finalizeImagePlaceholder(id: identifier, data: bytes, fileExtension: ext, originalDate: date)
                    }
                } catch {
                    self.markPlaceholderFailed(id: identifier)
                }
            }
        }
    }

    var hasLoadingAttachments: Bool { attachments.contains { $0.loadState == .loading } }

    func finalizeImagePlaceholder(id: UUID, data: Data, fileExtension: String?, originalDate: Date? = nil) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        let supplied = fileExtension?.lowercased()
        let accepted: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "bmp"]
        let ext = supplied.flatMap { accepted.contains($0) ? $0 : nil } ?? Self.detectImageType(from: data) ?? "bin"
        let name = AttachmentWorkspace.generatedName("photo", extension: ext)
        do {
            let url = try AttachmentWorkspace.write(data, named: name, date: originalDate)
            attachments[index] = InputAttachment(id: id, fileName: name, cacheURL: url, kind: .image)
        } catch { markPlaceholderFailed(id: id) }
    }

    func finalizeVideoPlaceholder(id: UUID, from source: URL, originalDate: Date? = nil) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
        let name = AttachmentWorkspace.generatedName("video", extension: ext)
        do {
            let url = try AttachmentWorkspace.copy(source, named: name, date: originalDate)
            attachments[index] = InputAttachment(id: id, fileName: name, cacheURL: url, kind: .video)
        } catch { markPlaceholderFailed(id: id) }
    }

    func markPlaceholderFailed(id: UUID) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        attachments[index].loadState = .failed
    }

    func addFileAttachment(from source: URL, originalDate: Date? = nil) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let name = source.lastPathComponent
        guard let url = try? AttachmentWorkspace.copy(source, named: AttachmentWorkspace.token() + "_" + name, date: originalDate) else { return }
        let ext = source.pathExtension.lowercased()
        // When the file cannot report its own type, the extension's registered type still decides.
        let type = (try? source.resourceValues(forKeys: [.contentTypeKey]))?.contentType ?? UTType(filenameExtension: ext)
        let kind: InputAttachment.Kind
        if ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "bmp"].contains(ext) || type?.conforms(to: .image) == true { kind = .image }
        else if ["mp4", "mov", "m4v", "avi", "mkv"].contains(ext) || type?.conforms(to: .movie) == true { kind = .video }
        else { kind = Self.detectImageType(atFileURL: source) == nil ? .document : .image }
        attachments.append(InputAttachment(fileName: name, cacheURL: url, kind: kind))
    }

    func addDataAttachment(data: Data, fileName: String) {
        var name = fileName
        let ext = (name as NSString).pathExtension.lowercased()
        let kind: InputAttachment.Kind
        if ["png", "jpg", "jpeg", "gif", "webp", "heic"].contains(ext) { kind = .image }
        else if ["mp4", "mov", "m4v", "avi", "mkv"].contains(ext) { kind = .video }
        else if let detected = Self.detectImageType(from: data) {
            kind = .image
            name = (ext.isEmpty ? name : (name as NSString).deletingPathExtension) + "." + detected
        } else { kind = .document }
        guard let url = try? AttachmentWorkspace.write(data, named: AttachmentWorkspace.token() + "_" + name, date: nil) else { return }
        attachments.append(InputAttachment(fileName: name, cacheURL: url, kind: kind))
    }

    /// Attaches bytes as a document whatever they look like. False when the file could not be written.
    func addDocumentAttachment(data: Data, fileName: String) -> Bool {
        guard let url = try? AttachmentWorkspace.write(data, named: AttachmentWorkspace.token() + "_" + fileName, date: nil) else {
            return false
        }
        attachments.append(InputAttachment(fileName: fileName, cacheURL: url, kind: .document))
        return true
    }

    nonisolated static func detectImageType(from data: Data) -> String? {
        let header = Array(data.prefix(12))
        guard header.count >= 4 else { return nil }
        let signatures: [(String, [UInt8])] = [
            ("png", [137, 80, 78, 71]), ("jpg", [255, 216, 255]),
            ("gif", [71, 73, 70, 56]), ("bmp", [66, 77]),
            ("tiff", [73, 73, 42, 0]), ("tiff", [77, 77, 0, 42])
        ]
        for (type, marker) in signatures where header.starts(with: marker) { return type }
        guard header.count == 12 else { return nil }
        let leading = String(bytes: header[0..<4], encoding: .ascii)
        let middle = String(bytes: header[4..<8], encoding: .ascii)
        let trailing = String(bytes: header[8..<12], encoding: .ascii)
        if leading == "RIFF", trailing == "WEBP" { return "webp" }
        if middle == "ftyp", let trailing, ["heic", "heix", "mif1"].contains(trailing) { return "heic" }
        return nil
    }

    nonisolated static func detectImageType(atFileURL url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 12) else { return nil }
        return detectImageType(from: data)
    }

    func removeAttachment(_ attachment: InputAttachment) {
        attachments.removeAll { $0.id == attachment.id }
        Self.cleanupAttachmentFiles([attachment])
    }

    func moveAttachment(fromID: UUID, toID: UUID) {
        guard fromID != toID,
              let from = attachments.firstIndex(where: { $0.id == fromID }),
              let to = attachments.firstIndex(where: { $0.id == toID }) else { return }
        let moved = attachments.remove(at: from)
        attachments.insert(moved, at: to)
    }

    func clearAttachments() { attachments.removeAll() }

    nonisolated static func cleanupAttachmentFiles(_ files: [InputAttachment]) {
        for file in files where file.cacheURL.path != "/dev/null" {
            try? FileManager.default.removeItem(at: file.cacheURL)
        }
    }

    nonisolated static func uniqueFileName(for name: String, in directory: URL) -> String {
        let suffix = (name as NSString).pathExtension
        let stem = suffix.isEmpty ? name : (name as NSString).deletingPathExtension
        var candidate = name, number = 0
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            number += 1
            candidate = stem + "_" + String(number) + (suffix.isEmpty ? "" : "." + suffix)
        }
        return candidate
    }

    nonisolated static func upload(_ file: InputAttachment, index: Int, to directory: URL, fallbackDate: Date,
                                  tag: String) -> (meta: AttachmentMeta, imageData: Data?)? {
        let name = uniqueFileName(for: file.fileName, in: directory)
        let destination = directory.appendingPathComponent(name)
        do {
            try FileManager.default.copyItem(at: file.cacheURL, to: destination)
            let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            let date = attributes[.modificationDate] as? Date ?? fallbackDate
            let metadata = AttachmentMeta(path: "/var/senko/attachments/uploads/" + name, size: size, modified: date)
            let bytes = file.kind == .image ? try? Data(contentsOf: destination) : nil
            return (metadata, bytes)
        } catch { return nil }
    }

    func processAttachments(_ files: [InputAttachment], uploadsDir: URL, nowStr: String) -> (parts: [AgentContentPart], metas: [AttachmentMeta]) {
        var parts: [AgentContentPart] = [], metas: [AttachmentMeta] = []
        var images = 0
        for (index, file) in files.enumerated() {
            guard let result = Self.upload(file, index: index, to: uploadsDir, fallbackDate: Date(), tag: "attachments") else { continue }
            metas.append(result.meta)
            if let bytes = result.imageData {
                images += 1
                if images <= 20 {
                    parts.append(.text("[attached image: \(result.meta.path)]"))
                    let encoded = ImageReencoder.shrunk(bytes, maxEdge: 2000) ?? bytes
                    let mime: String
                    switch file.cacheURL.pathExtension.lowercased() {
                    case "gif": mime = "image/gif"
                    case "webp": mime = "image/webp"
                    case "png": mime = encoded == bytes ? "image/png" : "image/jpeg"
                    default: mime = "image/jpeg"
                    }
                    parts.append(.imageData(data: encoded, mimeType: mime, linuxPath: result.meta.path))
                } else {
                    parts.append(.text(Self.imagePlaceholderText(data: bytes, originalPath: result.meta.path, snapshotPath: nil)))
                }
            }
        }
        if !metas.isEmpty {
            let entries = metas.map { "  <file path=\"\($0.path)\" url=\"\($0.senkoURL)\" size=\"\($0.size)\" modified=\"\(nowStr)\" />" }
            parts.append(.text((["<user-attached-files>"] + entries + ["</user-attached-files>"]).joined(separator: "\n")))
        }
        if images > 20 {
            parts.append(.text("<system-reminder>Only 20 of \(images) images are inlined above. The remaining \(images - 20) are saved to disk — use read_image to view them. To stay within the context image limit (20), process images in batches: read a batch, analyze, then summarize your findings before reading the next batch.</system-reminder>"))
        }
        return (parts, metas)
    }
}

private enum AttachmentWorkspace {
    nonisolated static func token() -> String { String(UUID().uuidString.prefix(8)) }
    nonisolated static func generatedName(_ prefix: String, extension ext: String) -> String {
        prefix + "_" + token() + "." + ext
    }
    nonisolated static func destination(_ name: String) throws -> URL {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("InputAttachments", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(name)
    }
    nonisolated static func stamp(_ url: URL, date: Date?) {
        guard let date else { return }
        try? FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
    }
    nonisolated static func write(_ data: Data, named name: String, date: Date?) throws -> URL {
        let url = try destination(name)
        try data.write(to: url)
        stamp(url, date: date)
        return url
    }
    nonisolated static func copy(_ source: URL, named name: String, date: Date?) throws -> URL {
        let url = try destination(name)
        let attributes = try? FileManager.default.attributesOfItem(atPath: source.path)
        try FileManager.default.copyItem(at: source, to: url)
        stamp(url, date: date ?? attributes?[.modificationDate] as? Date)
        return url
    }
}

private struct AttachmentMovieTransfer: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let file = received.file
            let owned = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(file.pathExtension)
            try FileManager.default.copyItem(at: file, to: owned)
            return AttachmentMovieTransfer(url: owned)
        }
    }
}
