import Foundation

/// Writes chats to a JSON or plain-text file, a batch of messages at a time
/// so a long history never sits in memory whole. A chat starts at its first
/// user message; rows that only carry tool results are skipped.
enum SessionExport {
    enum Format {
        case json, plainText

        var fileExtension: String { self == .json ? "json" : "txt" }
    }

    typealias Messages = @Sendable (String) async -> [RawMessage]
    /// (messages done, messages known so far) — the total grows chat by chat.
    typealias Progress = @Sendable (Int, Int) -> Void

    static let storedMessages: Messages = { await ChatStore.shared.loadMessages(sessionId: $0) }

    /// The file name for an export: the chat's title (60 characters, no
    /// slashes or colons) for one titled chat, else a count.
    static func baseName(for sessions: [ChatSession], requested: Int) -> String {
        guard requested == 1, let title = sessions.first?.title else { return "senko-sessions-\(requested)" }
        return title.prefix(60).replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    }

    /// What is exported of a chat, or nil when it has no user message.
    static func exported(_ rows: [RawMessage]) -> ArraySlice<RawMessage>? {
        rows.firstIndex { $0.role == .user }.map { rows[$0...] }
    }

    // MARK: JSON

    /// `[ {session fields…, "messages": [ … ]}, … ]`, pretty-printed with sorted
    /// keys. Chats without a user message are left out.
    static func writeJSON(_ sessions: [ChatSession], to url: URL, messages: Messages = storedMessages,
                          progress: @escaping Progress) async throws -> ExportSummary {
        let out = try Output(url, code: 1)
        let dates = ISO8601DateFormatter()
        var summary = ExportSummary()
        var done = 0
        var wroteSession = false
        try out.write("[\n")
        for session in sessions {
            guard let rows = exported(await messages(session.id)) else { continue }
            let total = done + rows.count
            progress(done, total)
            try out.write(wroteSession ? ",\n" : "")
            wroteSession = true
            // The session object is left open so its messages can follow.
            var header = try pretty(sessionFields(session, dates: dates))
            if header.hasSuffix("}") { header.removeLast() }
            try out.write(header + ",\n  \"messages\": [\n")
            var pending: [[String: Any]] = []
            var wroteMessage = false
            func flush() throws {
                for message in pending {
                    try out.write((wroteMessage ? ",\n" : "") + pretty(message))
                    wroteMessage = true
                }
                pending.removeAll(keepingCapacity: true)
            }
            for row in rows {
                done += 1
                guard !row.isToolResultOnly else { continue }
                let parts = row.parts.map { jsonPart($0, summary: &summary) }
                guard !parts.isEmpty else { continue }
                pending.append(messageFields(row, parts: parts, dates: dates))
                summary.totalMessages += 1
                summary.include(row.createdAt)
                if pending.count >= 50 {
                    try flush()
                    progress(done, total)
                }
            }
            try flush()
            try out.write("\n  ]\n}")
            progress(done, total)
        }
        try out.write("\n]\n")
        return summary
    }

    private static func sessionFields(_ session: ChatSession, dates: ISO8601DateFormatter) -> [String: Any] {
        var fields: [String: Any] = ["id": session.id, "modelId": session.modelId,
                                     "createdAt": dates.string(from: session.createdAt),
                                     "updatedAt": dates.string(from: session.updatedAt)]
        fields["title"] = session.title
        fields["category"] = session.category
        return fields
    }

    private static func messageFields(_ row: RawMessage, parts: [[String: Any]], dates: ISO8601DateFormatter) -> [String: Any] {
        var fields: [String: Any] = ["role": row.role.rawValue, "parts": parts, "createdAt": dates.string(from: row.createdAt)]
        if let usage = row.tokenUsage, let data = try? JSONEncoder().encode(usage) {
            fields["tokenUsage"] = try? JSONSerialization.jsonObject(with: data)
        }
        if let reasoning = row.reasoningContent, !reasoning.isEmpty { fields["reasoning"] = reasoning }
        return fields
    }

    /// Tool output is kept to 2,000 characters; attachments are only noted.
    private static func jsonPart(_ part: ContentPart, summary: inout ExportSummary) -> [String: Any] {
        switch part {
        case .text(let text):
            return ["type": "text", "text": text]
        case .toolUse(let use):
            var fields: [String: Any] = ["type": "tool_use", "name": use.name]
            fields["description"] = use.description
            if !use.input.isEmpty { fields["input"] = use.input }
            return fields
        case .toolResult(let result):
            var fields: [String: Any] = ["type": "tool_result", "tool": result.toolUseId, "success": result.success]
            if !result.output.isEmpty {
                fields["output"] = result.output.count > 2000 ? String(result.output.prefix(2000)) + "\n…[truncated]" : result.output
            }
            fields["snapshot"] = result.snapshot?.text
            fields["duration"] = result.snapshot?.duration
            return fields
        case .mediaRef:
            summary.attachmentCount += 1
            return ["type": "media", "note": "image/file attachment"]
        }
    }

    private static func pretty(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]), as: UTF8.self)
    }

    // MARK: Plain text

    /// Each chat as a "# title" header and its messages as "[User] HH:mm" or
    /// "[Senko] HH:mm" blocks, chats separated by a rule. A chat without a
    /// user message still gets its header.
    static func writePlainText(_ sessions: [ChatSession], to url: URL, messages: Messages = storedMessages,
                               progress: @escaping Progress) async throws -> ExportSummary {
        let out = try Output(url, code: 2)
        let day = DateFormatter()
        day.dateStyle = .medium
        day.timeStyle = .short
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        var summary = ExportSummary()
        var done = 0
        for (index, session) in sessions.enumerated() {
            if index > 0 { try out.write("\n\n" + String(repeating: "=", count: 60) + "\n\n") }
            try out.write("# \(session.title ?? "Untitled")\nModel: \(session.modelId)\nCreated: \(day.string(from: session.createdAt))\n"
                          + String(repeating: "-", count: 40) + "\n")
            guard let rows = exported(await messages(session.id)) else { continue }
            let total = done + rows.count
            progress(done, total)
            var sinceProgress = 0
            for row in rows {
                done += 1
                guard !row.isToolResultOnly else { continue }
                let body = row.parts.compactMap { textPart($0, summary: &summary) }.joined(separator: "\n")
                if !body.isEmpty {
                    try out.write("\n[\(row.role == .user ? "User" : "Senko")] \(clock.string(from: row.createdAt))\n\(body)\n---\n")
                    summary.totalMessages += 1
                    summary.include(row.createdAt)
                }
                sinceProgress += 1
                if sinceProgress >= 50 {
                    sinceProgress = 0
                    progress(done, total)
                }
            }
            progress(done, total)
        }
        return summary
    }

    /// Tool calls by their description, results by their first 200
    /// characters (or ok / failed), attachments as a note. Empty text is left out.
    private static func textPart(_ part: ContentPart, summary: inout ExportSummary) -> String? {
        switch part {
        case .text(let text):
            return text.isEmpty ? nil : text
        case .toolUse(let use):
            return "[Tool: \(use.description ?? use.name)]"
        case .toolResult(let result):
            guard let text = result.snapshot?.text, !text.isEmpty else { return "[Result: \(result.success ? "ok" : "failed")]" }
            return "[Result: \(text.count > 200 ? String(text.prefix(200)) + "…" : text)]"
        case .mediaRef:
            summary.attachmentCount += 1
            return "[Attachment]"
        }
    }

    // MARK: Files

    /// Zips a folder (the system's own archiving for uploads) into `zip`, replacing it.
    static func zip(_ folder: URL, to zip: URL) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            var failure: NSError?
            NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &failure) { archive in
                do {
                    if FileManager.default.fileExists(atPath: zip.path) { try FileManager.default.removeItem(at: zip) }
                    try FileManager.default.copyItem(at: archive, to: zip)
                    done.resume()
                } catch {
                    done.resume(throwing: error)
                }
            }
            if let failure { done.resume(throwing: failure) }
        }
    }

    /// A new file, written to as text.
    private final class Output {
        private let handle: FileHandle

        init(_ url: URL, code: Int) throws {
            FileManager.default.createFile(atPath: url.path, contents: nil)
            guard let handle = FileHandle(forWritingAtPath: url.path) else { throw NSError(domain: "ExportStream", code: code) }
            self.handle = handle
        }

        deinit { try? handle.close() }

        func write(_ text: String) throws {
            if !text.isEmpty { try handle.write(contentsOf: Data(text.utf8)) }
        }
    }
}

extension ExportSummary {
    /// Widens the time range to take in `date`.
    mutating func include(_ date: Date) {
        if earliest.map({ date < $0 }) ?? true { earliest = date }
        if latest.map({ date > $0 }) ?? true { latest = date }
    }
}

/// What deleting chats removes: their files on disk and a share of the
/// database, for the confirmation sheet.
struct SessionDeleteInfo {
    let sessionCount: Int
    /// The first three files found.
    let fileNames: [String]
    let totalFileCount: Int
    /// Bytes: the files plus the chats' even share of the database.
    let totalSize: Int64
    /// What the chats made or were given, one entry per top-level item; the
    /// sheet asks which of these go with the chats. The rest are kept.
    var artifacts: [ChatArtifact] = []

    static var sessionsRoot: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("SenkoChat/senko", isDirectory: true)
    }

    static var database: URL {
        LegacyStorageMigration.chatDatabase(in: FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoChat", isDirectory: true))
    }

    static func measure(_ ids: Set<String>, of totalSessions: Int, titles: [String: String] = [:],
                        root: URL = sessionsRoot, database: URL = database) -> SessionDeleteInfo {
        let fm = FileManager.default
        var size: Int64 = 0
        if let databaseSize = (try? fm.attributesOfItem(atPath: database.path))?[.size] as? Int64 {
            size += databaseSize * Int64(ids.count) / Int64(max(totalSessions, 1))
        }
        var names: [String] = []
        var count = 0
        for id in ids {
            guard let files = fm.enumerator(at: root.appendingPathComponent(id, isDirectory: true),
                                            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { continue }
            for case let file as URL in files {
                let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values?.isRegularFile == true else { continue }
                size += Int64(values?.fileSize ?? 0)
                count += 1
                if names.count < 3 { names.append(file.lastPathComponent) }
            }
        }
        let artifacts = ids.sorted().flatMap { ChatArtifact.list(in: $0, title: titles[$0] ?? "", root: root) }
        return SessionDeleteInfo(sessionCount: ids.count, fileNames: names, totalFileCount: count, totalSize: size,
                                 artifacts: artifacts)
    }

    /// Removes a deleted chat's files, its browser data and its preview store.
    @MainActor
    static func removeFiles(of sessionId: String, root: URL = sessionsRoot) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(sessionId, isDirectory: true))
        BrowserTabPool.deletePersistedData(for: sessionId)
        PreviewDataStore.remove(forChat: sessionId)
    }
}

/// One top-level item a chat made or was given: a file or folder directly
/// inside its workspace, images or attachments folder.
struct ChatArtifact: Identifiable, Hashable, Sendable {
    /// The chat folders that hold the user's things, in the order the sheet lists them.
    /// `offloads` and `browser` are the agent's own working data and always go with the chat.
    static let folders = ["workspace", "images", "attachments"]

    let sessionId: String
    let chatTitle: String
    let folder: String
    let name: String
    let isDirectory: Bool
    let fileCount: Int
    let size: Int64

    var id: String { "\(sessionId)/\(relativePath)" }
    /// Relative to the chat folder: `workspace/report.pdf`.
    var relativePath: String { "\(folder)/\(name)" }

    static func list(in sessionId: String, title: String, root: URL) -> [ChatArtifact] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        var items: [ChatArtifact] = []
        for folder in folders {
            let dir = root.appendingPathComponent(sessionId, isDirectory: true).appendingPathComponent(folder, isDirectory: true)
            guard let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            else { continue }
            var found: [ChatArtifact] = []
            for child in children {
                let values = try? child.resourceValues(forKeys: Set(keys))
                var count = 0, size: Int64 = 0
                if values?.isDirectory == true {
                    let walker = fm.enumerator(at: child, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
                    while let file = walker?.nextObject() as? URL {
                        let v = try? file.resourceValues(forKeys: Set(keys))
                        guard v?.isRegularFile == true else { continue }
                        count += 1
                        size += Int64(v?.fileSize ?? 0)
                    }
                    guard count > 0 else { continue }
                } else {
                    guard values?.isRegularFile == true else { continue }
                    count = 1
                    size = Int64(values?.fileSize ?? 0)
                }
                found.append(ChatArtifact(sessionId: sessionId, chatTitle: title, folder: folder, name: child.lastPathComponent,
                                          isDirectory: values?.isDirectory == true, fileCount: count, size: size))
            }
            items += found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return items
    }
}

/// Moves the files a user keeps out of a chat that is being deleted, into
/// shared/Kept from chats/<chat title>/ where Files and every chat can reach them.
enum ChatArtifactKeeper {
    static let folderName = "Kept from chats"

    /// Moves `items` (all from one chat) and returns each move, source to destination.
    /// Items that fail to move are left in place and go with the chat.
    static func keep(_ items: [ChatArtifact], sessionsRoot: URL = SessionDeleteInfo.sessionsRoot,
                     sharedRoot: URL = SenkoPaths.shared) -> [(from: URL, to: URL)] {
        guard let first = items.first else { return [] }
        let fm = FileManager.default
        let parent = sharedRoot.appendingPathComponent(folderName, isDirectory: true)
        let target = unique(parent.appendingPathComponent(folderTitle(first.chatTitle), isDirectory: true))
        do { try fm.createDirectory(at: target, withIntermediateDirectories: true) } catch { return [] }
        var moves: [(from: URL, to: URL)] = []
        for item in items {
            let source = sessionsRoot.appendingPathComponent(item.sessionId, isDirectory: true)
                .appendingPathComponent(item.relativePath, isDirectory: item.isDirectory)
            let destination = unique(target.appendingPathComponent(item.name, isDirectory: item.isDirectory))
            do {
                try fm.moveItem(at: source, to: destination)
                moves.append((source, destination))
            } catch {
                do {
                    try fm.copyItem(at: source, to: destination)
                    moves.append((source, destination))
                } catch { try? fm.removeItem(at: destination) }
            }
        }
        if moves.isEmpty { try? fm.removeItem(at: target) }
        return moves
    }

    /// A folder name from a chat title: no path separators, no leading dot, at most 80 characters.
    static func folderTitle(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let short = String(cleaned.prefix(80)).trimmingCharacters(in: .whitespaces)
        return short.isEmpty ? "Chat" : short
    }

    /// `url`, or `name 2.ext`, `name 3.ext`… when something is already there.
    static func unique(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let dir = url.deletingLastPathComponent()
        let ext = url.hasDirectoryPath ? "" : url.pathExtension
        let stem = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        var n = 2
        while true {
            let name = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            let candidate = dir.appendingPathComponent(name, isDirectory: url.hasDirectoryPath)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }
}
