import Foundation

enum ArtifactKind: String, Equatable {
    case web, image, video, audio, document, text, code, file

    private static let byExtension: [String: ArtifactKind] = {
        var map: [String: ArtifactKind] = [:]
        let lists: [(ArtifactKind, String)] = [
            (.web, "html htm"), (.image, "png jpg jpeg gif webp heic svg"), (.video, "mp4 mov m4v webm"),
            (.audio, "mp3 m4a wav aac ogg flac"), (.document, "pdf doc docx xls xlsx ppt pptx key pages numbers csv"),
            (.text, "md markdown txt json log"), (.code, "py js ts swift kt sh css c cpp h java go rs rb"),
        ]
        for (kind, list) in lists { for ext in list.split(separator: " ") { map[String(ext)] = kind } }
        return map
    }()

    /// Kind from the text after the last `.` of `fileName`, lower-cased; `.file` without a known extension.
    static func forFile(_ fileName: String) -> ArtifactKind {
        guard let dot = fileName.lastIndex(of: ".") else { return .file }
        return byExtension[fileName[fileName.index(after: dot)...].lowercased()] ?? .file
    }
}

/// Parsed ```artifact block (model-authored, untrusted). Contract and limits: src/shared/blocks/artifact/README.md.
struct ArtifactBlock: Equatable {
    static let language = "artifact"
    static let maxBytes = 4096, maxTitle = 80, maxDescription = 200, maxPath = 512
    static let pathPrefix = "/var/senko/"
    private static let roots: Set<String> = ["workspace", "attachments", "shared", "mounts"]

    var title: String
    var description: String?
    /// Valid sandbox path; when set, `url` is nil.
    var path: String?
    var url: URL?

    private var segments: [String]? {
        path.map { $0.dropFirst(Self.pathPrefix.count).split(separator: "/", omittingEmptySubsequences: false).map(String.init) }
    }

    var kind: ArtifactKind { segments.map { ArtifactKind.forFile($0.last!) } ?? .web }

    /// Last path segment, or the URL's host (with `:port`).
    var subtitle: String {
        if let segments { return segments.last! }
        let text = url?.absoluteString ?? ""
        let rest = text.range(of: "://").map { text[$0.upperBound...] } ?? Substring(text)
        return String(rest.prefix { !"/?#".contains($0) })
    }

    /// What "Open" hands to openURL: `senko://<dir>/<encoded segments>` or the URL.
    var openURL: URL? {
        guard let segments else { return url }
        return URL(string: "senko://" + segments[0] + "/" + segments.dropFirst().map(ContactBlock.percentEncode).joined(separator: "/"))
    }

    static func parse(_ text: String) -> ArtifactBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes),
              let title = (obj["title"] as? String)?.trimmedTruncated(maxTitle) else { return nil }
        let path = (obj["path"] as? String).flatMap { isValidPath($0) ? $0 : nil }
        let url = path == nil ? TrackBlock.safeURL(obj["url"] as? String) : nil
        guard path != nil || url != nil else { return nil }
        return ArtifactBlock(title: title, description: (obj["description"] as? String)?.trimmedTruncated(maxDescription),
                             path: path, url: url)
    }

    /// Contract "Path".
    static func isValidPath(_ p: String) -> Bool {
        guard p.unicodeScalars.count <= maxPath, p.hasPrefix(pathPrefix) else { return false }
        let segments = p.dropFirst(pathPrefix.count).split(separator: "/", omittingEmptySubsequences: false)
        guard segments.count >= 2, roots.contains(String(segments[0])) else { return false }
        return segments.allSatisfy { s in
            !s.isEmpty && s != "." && s != ".."
                && !s.unicodeScalars.contains { $0 == "\\" || $0.value < 0x20 || $0.value == 0x7F }
        }
    }
}
