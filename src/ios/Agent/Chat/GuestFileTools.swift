import Foundation

extension AIChatViewModel {
    struct FileToolResult: Sendable {
        let output: String
        let success: Bool
    }

    func executeFileRead(from json: String) async throws -> FileToolResult {
        guard let args = ToolArguments(json: json), let path = args.path() else {
            return FileToolResult(output: "Error: Missing required 'path' parameter", success: false)
        }
        guard let url = await resolvePathForDirectRead(path) else {
            return FileToolResult(output: "Error: Invalid path: \(path)", success: false)
        }
        let offset = max(1, args.int("offset") ?? 1)
        let lines = args.int("lines").map { max(1, $0) }
        let limit = max(1, min(FileReadWindow.characterCeiling, args.int("max_length") ?? toolResultCharacterLimit))
        let tail = args.string("direction") == "tail"
        let link = linuxPathToSenkoURL(path)
        return await Task.detached(priority: .utility) {
            do {
                let bytes = try Data(contentsOf: url)
                let output: String
                if bytes.prefix(512).contains(0) {
                    output = "[\(path) | \(bytes.count) bytes | binary file]\nHex preview: "
                        + bytes.prefix(64).map { String(format: "%02x", $0) }.joined(separator: " ")
                } else {
                    guard let text = String(data: bytes, encoding: .utf8) else {
                        return FileToolResult(output: "Error: \(path) is not valid UTF-8 text", success: false)
                    }
                    let window = FileReadWindow.make(text, offset: offset, lineLimit: lines, maxLength: limit, fromEnd: tail)
                    output = window.header(path: path, bytes: bytes.count) + "\n" + window.text
                }
                return FileToolResult(output: output + (link.map { "\nsenko_url: " + $0 } ?? ""), success: true)
            } catch {
                return FileToolResult(output: "Error reading \(path): \(error.localizedDescription)", success: false)
            }
        }.value
    }

    func executeFileWrite(from json: String) async throws -> FileToolResult {
        guard let args = ToolArguments(json: json), let path = args.path(), path.hasPrefix("/"),
              !path.contains("\0"), let content = args.string("content") else {
            return FileToolResult(output: "Error: Missing required absolute 'path' and/or 'content' parameters", success: false)
        }
        let append = args.bool("append") ?? false
        // Set by Senko, never by a model: this page is a new app and must not
        // land on a file that exists (`LocalModelRuntime.pageCalls`). The chat's
        // history can miss an app (compacted away, or made in the shell), so
        // the check is against the disk, and a taken folder gets a number.
        let newApp = args.bool(LocalModelRuntime.newAppArgument) ?? false
        let session = sessionId
        return await Task.detached(priority: .userInitiated) {
            var written = path
            do {
                try SandboxKernel.shared.withFiles(sessionID: session, writing: true) { files in
                    if newApp {
                        var copy = 2
                        // `stat` throws for a path that is not there: that path is free.
                        while (try? files.stat(written)) != nil {
                            written = LocalModelRuntime.sibling(of: path, number: copy)
                            copy += 1
                        }
                    }
                    try files.mkdir((written as NSString).deletingLastPathComponent)
                    let destination = try files.path(written, writing: true)
                    var data = append ? ((try? Data(contentsOf: destination)) ?? Data()) : Data()
                    data.append(contentsOf: content.utf8)
                    try data.write(to: destination)
                }
                let link = await self.linuxPathToSenkoURL(written)
                return FileToolResult(output: "\(append ? "Appended" : "Wrote") to \(written) (\(content.utf8.count) bytes)"
                    + (link.map { "\nsenko_url: " + $0 } ?? ""), success: true)
            } catch {
                return FileToolResult(output: "Error writing \(written): \(error.localizedDescription)", success: false)
            }
        }.value
    }

    func executeFileEdit(from json: String) async throws -> FileToolResult {
        guard let args = ToolArguments(json: json), let path = args.path(),
              let old = args.string("old_string"), let replacement = args.string("new_string") else {
            return FileToolResult(output: "Error: Missing required parameters (path, old_string, new_string)", success: false)
        }
        guard let copy = await resolvePathForDirectRead(path) else {
            return FileToolResult(output: "Error: Invalid path: \(path)", success: false)
        }
        let all = args.bool("replace_all") ?? false
        let session = sessionId, link = linuxPathToSenkoURL(path)
        return await Task.detached(priority: .userInitiated) {
            guard let original = try? Data(contentsOf: copy), let text = String(data: original, encoding: .utf8) else {
                return FileToolResult(output: "Error: Could not read \(path) as UTF-8 text", success: false)
            }
            guard !old.isEmpty else {
                return FileToolResult(output: "Error: old_string must not be empty. Use file_write to create or overwrite files.", success: false)
            }
            let ranges: [Range<String.Index>], fuzzy: Bool
            switch FileEditMatcher.locate(old, in: text) {
            case .exact(let found): ranges = found; fuzzy = false
            case .folded(let found): ranges = found; fuzzy = true
            case .missing(let hint):
                return FileToolResult(output: "Error: old_string not found in \(path). Use file_read to view current file contents before editing.\n\n" + hint, success: false)
            }
            guard ranges.count == 1 || all else {
                return FileToolResult(output: "Error: old_string matches \(ranges.count) locations in \(path). Provide more surrounding context to make the match unique, or set replace_all: true to replace all occurrences.", success: false)
            }
            var edited = text
            for range in ranges.reversed() { edited.replaceSubrange(range, with: replacement) }
            let bytes = Data(edited.utf8)
            do {
                // Permission resolution and comparison share the runtime's file transaction.
                // A read-only symlink target is refused by the writable path resolver too.
                let saved = try SandboxKernel.shared.withFiles(sessionID: session, writing: true) { files in
                    let destination = try files.path(path, writing: true)
                    guard try Data(contentsOf: destination) == original else { return false }
                    try bytes.write(to: destination)
                    return true
                }
                guard saved else {
                    return FileToolResult(output: "Error: File changed while editing \(path). Re-read the file and try again.", success: false)
                }
                return FileToolResult(output: "Edited \(path) (\(ranges.count) replacement\(ranges.count == 1 ? "" : "s"), \(bytes.count) bytes)"
                    + (fuzzy ? " — fuzzy-matched: quotes/whitespace normalized" : "")
                    + (link.map { "\nsenko_url: " + $0 } ?? ""), success: true)
            } catch {
                return FileToolResult(output: "Error writing \(path): \(error.localizedDescription)", success: false)
            }
        }.value
    }

    func resolvePathForDirectRead(_ raw: String) async -> URL? {
        let path = GuestPaths.normalize(raw), session = sessionId
        guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
        return await Task.detached(priority: .utility) {
            try? SandboxKernel.shared.cachedReadFile(path, sessionID: session)
        }.value
    }

    func resolveSenkoPath(_ raw: String) async -> URL? {
        guard let url = URL(string: raw), url.scheme == "senko", let bucket = url.host else {
            return await resolvePathForDirectRead(raw)
        }
        for subpath in SenkoURLPathDecoding.subPathCandidates(for: url) {
            if let result = await resolvePathForDirectRead("/var/senko/\(bucket)/\(subpath)") { return result }
        }
        return nil
    }

    func linuxPathToSenkoURL(_ raw: String) -> String? {
        let path = GuestPaths.normalize(raw)
        let prefix = "/var/senko/"
        guard path.hasPrefix(prefix) else { return nil }
        let parts = path.dropFirst(prefix.count).split(separator: "/", maxSplits: 1)
        guard parts.count == 2, !parts[1].isEmpty,
              let encoded = String(parts[1]).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return "senko://\(parts[0])/\(encoded)"
    }

    func snapshotSenkoFiles() async -> [String: Date] {
        let session = sessionId
        return await Task.detached(priority: .utility) {
            (try? SandboxKernel.shared.withFiles(sessionID: session) { files in
                var dates: [String: Date] = [:]
                var directories = ["/var/senko"]
                // Guest enumeration sees mounted buckets that are absent from the
                // host checkout of their parent directory. Do not follow symlinks.
                while let directory = directories.popLast() {
                    for info in (try? files.list(directory)) ?? [] {
                        let name = (info.path as NSString).lastPathComponent
                        guard !name.isEmpty, name != ".", name != ".." else { continue }
                        let path = directory + "/" + name
                        if info.isDirectory { directories.append(path) }
                        else if info.mode & 0o170000 == 0o100000, let date = RuntimeBrowserFiles.date(info.modified) {
                            dates[path] = date
                        }
                    }
                }
                return dates
            }) ?? [:]
        }.value
    }
}
