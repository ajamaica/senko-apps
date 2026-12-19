import Foundation

/// A lightweight index of Voice's existing Markdown exports. Opening one never
/// changes the editable draft or rewrites the file.
struct VoiceNoteArchive: Identifiable, Sendable, Equatable {
    let url: URL
    let title: String
    let preview: String
    let modified: Date
    var id: URL { url }

    struct Document: Sendable {
        let entry: VoiceNoteArchive
        let notes: String
        let transcript: String
    }

    static func list(in directory: URL) -> [VoiceNoteArchive] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? []
        return files.compactMap { url -> VoiceNoteArchive? in
            let name = url.deletingPathExtension().lastPathComponent
            guard name.hasPrefix("meeting-"), UUID(uuidString: String(name.dropFirst("meeting-".count))) != nil,
                  url.pathExtension == "md", let info = try? url.resourceValues(forKeys: keys),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let file = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? file.close() }
            guard let data = try? file.read(upToCount: 1024) else { return nil }
            let lines = String(decoding: data, as: UTF8.self).components(separatedBy: .newlines)
            guard let header = lines.first, header.hasPrefix("# ") else { return nil }
            let preview = lines.dropFirst().first { !$0.isEmpty && !$0.hasPrefix("#") } ?? ""
            return VoiceNoteArchive(url: url, title: String(header.dropFirst(2)), preview: preview,
                                    modified: info.contentModificationDate ?? .distantPast)
        }.sorted { $0.modified > $1.modified }
    }

    func read() throws -> Document {
        let content = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
        let body = String(content.drop(while: { $0 != "\n" }))
        guard let marker = body.range(of: "\n## Transcript\n") else {
            return Document(entry: self, notes: "", transcript: body.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return Document(entry: self, notes: body[..<marker.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines),
                        transcript: body[marker.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Deletes a saved Voice note Markdown file only when it lives inside `directory` and matches
    /// Voice's `meeting-<UUID>.md` naming rule (never follows symlinks or deletes unrelated files).
    @discardableResult
    static func delete(_ url: URL, in directory: URL) throws -> Bool {
        let canonicalDir = directory.resolvingSymlinksInPath().standardizedFileURL
        let canonicalFile = url.standardizedFileURL
        let parent = canonicalFile.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let name = canonicalFile.deletingPathExtension().lastPathComponent
        guard parent == canonicalDir,
              canonicalFile.pathExtension == "md",
              name.hasPrefix("meeting-"),
              UUID(uuidString: String(name.dropFirst("meeting-".count))) != nil else {
            return false
        }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let info = try? canonicalFile.resourceValues(forKeys: keys),
              info.isRegularFile == true, info.isSymbolicLink != true else {
            return false
        }
        do {
            try FileManager.default.removeItem(at: canonicalFile)
            return true
        } catch CocoaError.fileNoSuchFile {
            return false
        }
    }
}
