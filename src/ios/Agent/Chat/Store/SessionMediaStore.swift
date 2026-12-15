import Foundation

private let logger = AppLogger(category: "ChatStore")

/// Per-session media files under `Library/SenkoChat/senko/<sessionId>/`.
/// Files only; no SQL.
struct SessionMediaStore {
    /// Library/SenkoChat/senko/
    let baseURL: URL

    /// Save media data to disk and return its MediaRef, or nil when nothing was saved.
    /// Files are saved to `Library/SenkoChat/senko/<sessionId>/<subdir>/<fileId>.<ext>`, whole or not at all;
    /// only a saved file is reported to the sync ledger.
    func save(
        data: Data, mimeType: String, sessionId: String,
        originalFileName: String? = nil, subdir: String = "attachments",
        linuxPath: String? = nil,
        markDirty: DirtyMarker
    ) -> MediaRef? {
        guard Self.isPlainFolderName(sessionId), Self.staysInside(subdir) else {
            logger.error("A chat media file was refused: its folder would leave the chat's folder")
            return nil
        }
        let fileId = UUID().uuidString
        let fileName = "\(fileId).\(Self.fileExtension(for: mimeType))"
        let relativePath = "\(sessionId)/\(subdir)/\(fileName)"
        let fileURL = baseURL.appendingPathComponent(relativePath)

        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // The error's domain and code only: its text names the file's full path.
            let failure = error as NSError
            logger.error("Could not write a chat media file (\(failure.domain) \(failure.code))")
            return nil
        }

        markDirty("SessionFile", "\(sessionId):\(subdir)/\(fileName)", "upsert")
        return MediaRef(
            id: fileId, relativePath: relativePath, mimeType: mimeType,
            originalFileName: originalFileName, linuxPath: linuxPath)
    }

    /// One path component that names a folder below the base: not empty, no `/`, not `.` or `..`.
    private static func isPlainFolderName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && name != "." && name != ".."
    }

    /// A relative path whose every component is a plain folder name.
    private static func staysInside(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !path.hasPrefix("/") && parts.allSatisfy { isPlainFolderName(String($0)) }
    }

    /// Delete all media for a session.
    func deleteAll(sessionId: String) {
        let fm = FileManager.default

        for subdir in ["browser", "attachments", "images"] {
            let dirURL = baseURL.appendingPathComponent("\(sessionId)/\(subdir)")
            if fm.fileExists(atPath: dirURL.path) {
                try? fm.removeItem(at: dirURL)
            }
        }
    }

    /// Returns a closure that resolves a MediaRef to a file URL.
    func fileURLResolver() -> (MediaRef) -> URL {
        let senko = baseURL
        return { ref in
            senko.appendingPathComponent(ref.relativePath)
        }
    }

    static func fileExtension(for mimeType: String) -> String {
        let known = [
            "image/jpeg": "jpg",
            "image/png": "png",
            "image/gif": "gif",
            "image/webp": "webp",
            "application/pdf": "pdf",
            "text/plain": "txt",
            "text/html": "html",
            "application/json": "json",
        ]
        return known[mimeType.lowercased()] ?? "bin"
    }
}
