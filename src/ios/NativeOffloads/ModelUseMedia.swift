import Foundation
import UIKit

/// Files `senko-model-use run` writes: media attachments, the `--output`
/// text file and the structured (`json`/`yaml`) result file.
enum ModelUseMedia {
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "heic"]
    static let audioExtensions: Set<String> = ["wav", "mp3", "m4a", "aac", "ogg", "flac"]
    static let videoExtensions: Set<String> = ["mp4", "mov", "webm", "mkv"]
    static let structuredExtensions: Set<String> = ["json", "yaml", "yml"]
    static let outputUnavailable = "Output is unavailable in this invocation"
    static let attachmentsUnavailable = "Attachments directory is unavailable for this invocation"

    static func isMedia(_ ext: String) -> Bool {
        imageExtensions.contains(ext) || audioExtensions.contains(ext) || videoExtensions.contains(ext)
    }

    /// Lower-cased extension of a path, "" when it has none.
    static func pathExtension(_ path: String?) -> String {
        guard let path else { return "" }
        return (path as NSString).pathExtension.lowercased()
    }

    // MARK: MIME types

    /// The MIME type without parameters, lower-cased.
    static func baseMIME(_ mime: String) -> String {
        (mime.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? "")
            .trimmingCharacters(in: .whitespaces).lowercased()
    }

    static func isPCM(_ mime: String) -> Bool { ["audio/l16", "audio/pcm"].contains(baseMIME(mime)) }

    static func nativeExtension(_ mime: String) -> String {
        switch baseMIME(mime) {
        case "image/png": "png"
        case "image/jpeg", "image/jpg": "jpg"
        case "image/webp": "webp"
        case "image/gif": "gif"
        case "audio/l16", "audio/pcm", "audio/wav", "audio/x-wav": "wav"
        case "audio/mp3", "audio/mpeg": "mp3"
        case "audio/aac", "audio/mp4": "m4a"
        case "video/mp4": "mp4"
        default: "bin"
        }
    }

    static func mimeType(forExtension ext: String) -> String? {
        switch ext {
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "webp": "image/webp"
        case "gif": "image/gif"
        case "wav": "audio/wav"
        case "mp3": "audio/mpeg"
        case "m4a": "audio/mp4"
        case "mp4": "video/mp4"
        default: nil
        }
    }

    /// `jpeg` and `jpg` name the same format.
    static func sameFormat(_ lhs: String, _ rhs: String) -> Bool {
        func canonical(_ ext: String) -> String { ext == "jpeg" ? "jpg" : ext }
        return canonical(lhs) == canonical(rhs)
    }

    // MARK: Names

    /// `model-use-<session tag><model slug>-<seconds>-<index>.<ext>`.
    static func generatedName(sessionID: String?, modelID: String, timestamp: Int, index: Int, mimeType: String) -> String {
        var tag = ""
        if let sessionID, !sessionID.isEmpty {
            tag = String(sessionID.replacingOccurrences(of: "-", with: "").prefix(8)) + "-"
        }
        let slug = modelID.replacingOccurrences(of: "/", with: "_")
        return "model-use-\(tag)\(slug)-\(timestamp)-\(index).\(nativeExtension(mimeType))"
    }

    /// `name` with `-n` before its extension (n ≥ 1).
    static func numbered(_ name: String, _ n: Int) -> String {
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        return ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"
    }

    // MARK: Conversion

    /// The bytes to write for `targetExtension`, and whether they were converted.
    static func convert(_ data: Data, from mime: String, to targetExtension: String) -> (data: Data, converted: Bool) {
        let target = targetExtension.lowercased()
        if isPCM(mime) && target == "wav" { return (wavWrapped(data, mime: mime), true) }
        if target.isEmpty || target == "bin" || sameFormat(target, nativeExtension(mime)) { return (data, false) }
        if baseMIME(mime).hasPrefix("image/"), imageExtensions.contains(target), let image = UIImage(data: data) {
            switch target {
            case "png": if let png = image.pngData() { return (png, true) }
            case "jpg", "jpeg": if let jpeg = image.jpegData(compressionQuality: 0.92) { return (jpeg, true) }
            default: break
            }
        }
        return (data, false)
    }

    /// A 16-bit mono PCM payload behind a 44-byte RIFF/WAVE header.
    static func wavWrapped(_ payload: Data, mime: String) -> Data {
        var rate: UInt32 = 24_000
        for parameter in mime.split(separator: ";").dropFirst() {
            let pair = parameter.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
            if pair.count == 2, pair[0].lowercased() == "rate", let value = UInt32(pair[1].trimmingCharacters(in: .whitespaces)) {
                rate = value
            }
        }
        var header = Data()
        func append(_ text: String) { header.append(contentsOf: Array(text.utf8)) }
        func append32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) } }
        let size = UInt32(clamping: payload.count)
        append("RIFF"); append32(36 &+ size); append("WAVE")
        append("fmt "); append32(16); append16(1); append16(1)
        append32(rate); append32(rate &* 2); append16(2); append16(16)
        append("data"); append32(size)
        return header + payload
    }

    // MARK: Writers

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }

    static func prettyJSON(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    /// `--output` for a text answer: a small JSON object for `.json`, the
    /// text itself otherwise.
    static func textFileData(_ text: String, ext: String, date: Date) throws -> Data {
        guard ext == "json" else { return Data(text.utf8) }
        return try prettyJSON(["content": text, "timestamp": timestamp(date), "type": "text"])
    }

    /// `--output` with a `json`/`yaml`/`yml` extension on the non-streaming path.
    static func structuredFileData(ext: String, modelID: String, text: String, mediaFiles: [ModelUseMediaFile],
                                   usage: LLMUsage?, date: Date) throws -> Data {
        guard ext == "json" else {
            return Data(yaml(modelID: modelID, text: text, mediaFiles: mediaFiles, usage: usage, date: date).utf8)
        }
        var object: [String: Any] = ["model_id": modelID, "timestamp": timestamp(date)]
        if !text.isEmpty { object["content"] = text }
        if !mediaFiles.isEmpty { object["media_files"] = mediaFiles.map(\.json) }
        if let usage { object["usage"] = ["input_tokens": usage.inputTokens, "output_tokens": usage.outputTokens] }
        return try prettyJSON(object)
    }

    static func yaml(modelID: String, text: String, mediaFiles: [ModelUseMediaFile], usage: LLMUsage?, date: Date) -> String {
        var blocks: [(String, String)] = [
            ("model_id", "model_id: \(yamlQuoted(modelID))"),
            ("timestamp", "timestamp: \(yamlQuoted(timestamp(date)))"),
        ]
        if !text.isEmpty { blocks.append(("content", "content: \(yamlQuoted(text))")) }
        if !mediaFiles.isEmpty {
            var lines = ["media_files:"]
            for file in mediaFiles {
                let fields: [(String, String)] = [
                    ("mime_type", yamlQuoted(file.mimeType)), ("path", yamlQuoted(file.path)),
                    ("size", String(file.size)), ("type", yamlQuoted(file.type)),
                ]
                for (offset, field) in fields.enumerated() {
                    lines.append((offset == 0 ? "  - " : "    ") + "\(field.0): \(field.1)")
                }
            }
            blocks.append(("media_files", lines.joined(separator: "\n")))
        }
        if let usage {
            blocks.append(("usage", "usage:\n  input_tokens: \(usage.inputTokens)\n  output_tokens: \(usage.outputTokens)"))
        }
        return blocks.sorted { $0.0 < $1.0 }.map(\.1).joined(separator: "\n") + "\n"
    }

    /// A YAML double-quoted scalar.
    static func yamlQuoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case _ where scalar.value < 0x20: result += String(format: "\\u%04X", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
}

/// One saved media attachment, as reported to the guest.
struct ModelUseMediaFile: Equatable {
    let type: String
    let mimeType: String
    let path: String
    let size: Int

    var json: [String: Any] { ["type": type, "mime_type": mimeType, "path": path, "size": size] }
}

/// Writes files for one run through the invocation's path mapping.
struct ModelUseFileWriter {
    let context: ModelUseContext
    let modelID: String
    let outputHostPath: String?
    /// Unix seconds, taken once per run.
    let runTimestamp: Int
    let now: Date

    var outputExtension: String { ModelUseMedia.pathExtension(outputHostPath) }

    func guestPath(_ host: String) -> String { context.files?.guestPath(host) ?? "" }

    /// `--output` as a guest path, or JSON null without `--output`.
    var outputFileValue: Any { outputHostPath.map(guestPath) ?? NSNull() }

    /// Throws unless `host` maps to a guest path that maps back to `host`.
    func authorize(_ host: String) throws {
        guard let files = context.files, !files.isCancelled, let guest = files.guestPath(host),
              files.hostPath(guest, writing: true) == host else {
            throw ModelUseError.invalidInput(ModelUseMedia.outputUnavailable)
        }
    }

    private func attachmentsDirectory() throws -> String {
        guard let files = context.files else { throw ModelUseError.invalidInput(ModelUseMedia.outputUnavailable) }
        guard !files.isCancelled, let host = files.hostPath("/var/senko/attachments", writing: true) else {
            throw ModelUseError.invalidInput(ModelUseMedia.attachmentsUnavailable)
        }
        return host
    }

    /// Saves the response's media. Index 0 goes to a media `--output` when
    /// `firstToOutput`; the rest get generated names next to `--output` or in
    /// the attachments directory.
    func saveMedia(_ attachments: [LLMMediaAttachment], firstToOutput: Bool) throws -> [ModelUseMediaFile] {
        let ext = outputExtension
        var saved: [ModelUseMediaFile] = []
        var attachmentsHost: String?
        for (index, attachment) in attachments.enumerated() {
            if index == 0, firstToOutput, let output = outputHostPath, ModelUseMedia.isMedia(ext) {
                saved.append(try write(attachment, to: output, exclusive: false))
                continue
            }
            let name = ModelUseMedia.generatedName(sessionID: context.sessionID, modelID: modelID,
                                                   timestamp: runTimestamp, index: index, mimeType: attachment.mimeType)
            let directory: String
            if let output = outputHostPath, !ModelUseMedia.structuredExtensions.contains(ext) {
                directory = (output as NSString).deletingLastPathComponent
            } else {
                if attachmentsHost == nil { attachmentsHost = try attachmentsDirectory() }
                directory = attachmentsHost ?? ""
            }
            saved.append(try write(attachment, to: (directory as NSString).appendingPathComponent(name), exclusive: true))
        }
        return saved
    }

    /// Converts and writes one attachment. With `exclusive`, an existing file
    /// keeps its bytes and the name gains `-1`, `-2`, ….
    private func write(_ attachment: LLMMediaAttachment, to host: String, exclusive: Bool) throws -> ModelUseMediaFile {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(atPath: (host as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let targetExtension = ModelUseMedia.pathExtension(host)
        let (bytes, converted) = ModelUseMedia.convert(attachment.data, from: attachment.mimeType, to: targetExtension)
        var destination = host
        var attempt = 0
        while true {
            try authorize(destination)
            do {
                try bytes.write(to: URL(fileURLWithPath: destination), options: exclusive ? [.withoutOverwriting] : [.atomic])
                break
            } catch CocoaError.fileWriteFileExists where exclusive && attempt < 1000 {
                attempt += 1
                destination = (host as NSString).deletingLastPathComponent
                    + "/" + ModelUseMedia.numbered((host as NSString).lastPathComponent, attempt)
            }
        }
        let sameFormat = ModelUseMedia.sameFormat(targetExtension, ModelUseMedia.nativeExtension(attachment.mimeType))
        let reportedMIME = (converted || sameFormat ? ModelUseMedia.mimeType(forExtension: targetExtension) : nil)
            ?? attachment.mimeType
        ModelUseOffloadBridge.logger.info("Saved \(attachment.type.rawValue) (\(bytes.count) bytes) to \(destination)")
        return ModelUseMediaFile(type: attachment.type.rawValue, mimeType: reportedMIME,
                                 path: guestPath(destination), size: bytes.count)
    }

    /// Writes the text answer to `--output`.
    func writeText(_ text: String) throws {
        guard let output = outputHostPath else { return }
        try FileManager.default.createDirectory(atPath: (output as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        let data = try ModelUseMedia.textFileData(text, ext: outputExtension, date: now)
        try authorize(output)
        try data.write(to: URL(fileURLWithPath: output), options: [.atomic])
    }

    /// Writes the structured result file to `--output`.
    func writeStructured(text: String, mediaFiles: [ModelUseMediaFile], usage: LLMUsage?) throws {
        guard let output = outputHostPath else { return }
        try FileManager.default.createDirectory(atPath: (output as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        let ext = outputExtension
        let data = try ModelUseMedia.structuredFileData(ext: ext, modelID: modelID, text: text,
                                                        mediaFiles: mediaFiles, usage: usage, date: now)
        try authorize(output)
        try data.write(to: URL(fileURLWithPath: output), options: [.atomic])
    }
}
