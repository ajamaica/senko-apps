import Foundation
import UniformTypeIdentifiers

/// How a user turn's attachments reach the model. Every file is copied to the
/// chat's uploads and listed in a `<user-attached-files>` block; images are
/// also inlined as bytes, up to a count (and, when sending, a byte budget),
/// and past that described in text so the model can read them back.
enum UserTurnParts {
    /// Send compresses images to the per-image budget and caps the message's
    /// image bytes; retry and the queue only resize, with no byte cap.
    enum Policy { case send, queued }

    enum Decision: Equatable {
        case inline(mime: String)
        case placeholder
    }

    /// Whether the next image is inlined, given how many (and how many bytes)
    /// already were. `final` is the byte count after resizing/compressing.
    static func decide(_ policy: Policy, original: Int, final: Int, ext: String, inlined: Int, inlinedBytes: Int,
                       countLimit: Int, byteLimit: Int) -> Decision {
        guard inlined < countLimit else { return .placeholder }
        switch policy {
        case .send:
            guard inlinedBytes + final <= byteLimit else { return .placeholder }
            // Re-encoded output is always JPEG; untouched bytes keep their type.
            return .inline(mime: final != original ? "image/jpeg" : mime(forExtension: ext))
        case .queued:
            // Kept as before: only PNG notices the resize; GIF and WebP keep their type even when re-encoded.
            switch ext {
            case "png": return .inline(mime: final == original ? "image/png" : "image/jpeg")
            case "gif", "webp": return .inline(mime: mime(forExtension: ext))
            default: return .inline(mime: "image/jpeg")
            }
        }
    }

    private static func mime(forExtension ext: String) -> String {
        ["png": "image/png", "gif": "image/gif", "webp": "image/webp"][ext] ?? "image/jpeg"
    }

    /// The parts for one inlined image: where it was saved, then its bytes.
    static func inlined(_ data: Data, mime: String, path: String) -> [AgentContentPart] {
        [.text("[attached image: \(path)]"), .imageData(data: data, mimeType: mime, linuxPath: path)]
    }

    /// The listing of every saved file, all stamped with the send time.
    static func filesBlock(_ metas: [AttachmentMeta], stamped now: String) -> AgentContentPart? {
        guard !metas.isEmpty else { return nil }
        let rows = metas.map { "  <file path=\"\($0.path)\" url=\"\($0.senkoURL)\" size=\"\($0.size)\" modified=\"\(now)\" />\n" }
        return .text("<user-attached-files>\n" + rows.joined() + "</user-attached-files>")
    }

    /// Tells the model some images weren't inlined, and to read them in batches.
    static func omittedImagesReminder(inlined: Int, images: Int, limit: Int) -> AgentContentPart? {
        guard images > inlined else { return nil }
        return .text("<system-reminder>Only \(inlined) of \(images) images are inlined above."
            + " The remaining \(images - inlined) are saved to disk — use read_image to view them."
            + " To stay within the context image limit (\(limit)),"
            + " process images in batches: read a batch, analyze, then summarize your findings"
            + " before reading the next batch.</system-reminder>")
    }
}

/// What kind of attachment a file is, from its name, declared type or first bytes.
enum AttachmentKinds {
    static let imageExtensions = ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "bmp", "tiff"]
    static let videoExtensions = ["mp4", "mov", "m4v", "avi", "mkv"]
    /// Shortcuts files are judged by a shorter image list before sniffing.
    static let dataImageExtensions = ["jpg", "jpeg", "png", "gif", "webp", "heic"]

    /// A picked file: its declared type, then its extension, then its first bytes.
    static func ofPickedFile(ext: String, declared: UTType?, sniff: () -> String?) -> InputAttachment.Kind {
        if declared?.conforms(to: .image) == true || imageExtensions.contains(ext) { return .image }
        if declared?.conforms(to: .movie) == true || videoExtensions.contains(ext) { return .video }
        return sniff() != nil ? .image : .document
    }

    /// Bytes from Shortcuts: kind plus the name to save under. An image found
    /// only by sniffing gets the matching extension (replacing an unknown one).
    static func ofData(_ data: Data, named name: String) -> (kind: InputAttachment.Kind, name: String) {
        let ext = (name as NSString).pathExtension.lowercased()
        if dataImageExtensions.contains(ext) { return (.image, name) }
        if videoExtensions.contains(ext) { return (.video, name) }
        guard let sniffed = imageType(of: data) else { return (.document, name) }
        return (.image, (ext.isEmpty ? name : (name as NSString).deletingPathExtension) + ".\(sniffed)")
    }

    /// The extension a picked photo is saved with: the given one when it is
    /// an image extension, else what the bytes say, else "bin".
    static func photoExtension(given: String?, data: Data) -> String {
        if let ext = given?.lowercased(), imageExtensions.contains(ext) { return ext }
        return imageType(of: data) ?? "bin"
    }

    /// The image format a file's first bytes announce, as an extension.
    static func imageType(of data: Data) -> String? {
        guard data.count >= 4 else { return nil }
        let b = [UInt8](data.prefix(12))
        func starts(_ prefix: [UInt8], at offset: Int = 0) -> Bool {
            b.count >= offset + prefix.count && Array(b[offset..<(offset + prefix.count)]) == prefix
        }
        if starts([0xFF, 0xD8, 0xFF]) { return "jpg" }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if starts(Array("GIF8".utf8)) { return "gif" }
        if data.count >= 12, starts(Array("RIFF".utf8)), starts(Array("WEBP".utf8), at: 8) { return "webp" }
        if data.count >= 12, starts(Array("ftyp".utf8), at: 4),
           let brand = String(bytes: b[8..<12], encoding: .ascii), ["heic", "heix", "mif1"].contains(where: brand.hasPrefix) {
            return "heic"
        }
        if starts(Array("BM".utf8)) { return "bmp" }
        if starts([0x49, 0x49, 0x2A, 0x00]) || starts([0x4D, 0x4D, 0x00, 0x2A]) { return "tiff" }
        return nil
    }

    /// `name`, or the first of name_1, name_2… (before the extension) that `taken` says is free.
    static func uniqueName(_ name: String, taken: (String) -> Bool) -> String {
        guard taken(name) else { return name }
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        return (1...).lazy.map { ext.isEmpty ? "\(stem)_\($0)" : "\(stem)_\($0).\(ext)" }.first { !taken($0) }!
    }
}
