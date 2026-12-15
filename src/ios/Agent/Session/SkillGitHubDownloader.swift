import Foundation

@MainActor
struct SkillGitHubDownloader {
    struct Outcome {
        var filesWritten = 0
        var filesFailed = 0
        var reason: String?
        var isComplete: Bool { filesFailed == 0 && reason == nil }
        mutating func record(_ message: String, fileFailure: Bool = false) {
            if fileFailure { filesFailed += 1 }
            if reason == nil { reason = message }
        }
    }
    enum Failure: LocalizedError {
        case http(Int, URL), nonHTTP(URL), invalidContents(URL), invalidDownloadURL(String)
        var errorDescription: String? {
            switch self {
            case .http(let status, let url): return "GitHub download HTTP \(status) for \(url.absoluteString)"
            case .nonHTTP(let url): return "GitHub download non-HTTP response for \(url.absoluteString)"
            case .invalidContents(let url): return "GitHub contents API returned invalid directory JSON for \(url.absoluteString)"
            case .invalidDownloadURL(let path): return "Missing or invalid download_url for \(path)"
            }
        }
    }
    var send: (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    var sleep: () async throws -> Void = { try await Task.sleep(nanoseconds: 1_500_000_000) }

    func document(_ source: SkillGitHubSource) async throws -> Data {
        // Preflight retains its single attempt and exact HTTP200 requirement.
        try await fetch(source.documentURL, contents: false, retry: false, isCurrent: { true })
    }

    func siblings(_ source: SkillGitHubSource, destination: URL,
                  isCurrent: () -> Bool = { true }) async -> Outcome {
        enum Work {
            case directory([String])
            case file([String], String?)
        }
        var pending: [Work] = [.directory([])], result = Outcome()
        while let work = pending.popLast() {
            guard !Task.isCancelled, isCurrent() else {
                result.record("Skill download cancelled or superseded."); break
            }
            switch work {
            case .directory(let relative):
                guard relative.count <= 5 else {
                    result.record("Max recursion depth (5) at \((source.directory + relative).joined(separator: "/")) — stopping")
                    continue
                }
                let url = source.contentsURL(relativeDirectory: relative)
                do {
                    let data = try await fetch(url, contents: true, retry: true, isCurrent: isCurrent)
                    guard let items = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
                        throw Failure.invalidContents(url)
                    }
                    var children: [Work] = []
                    for item in items {
                        guard let name = item["name"] as? String, let type = item["type"] as? String else { continue }
                        guard type == "dir" || type == "file" else { continue }
                        if relative.isEmpty && type == "file" && name.uppercased() == "SKILL.MD" { continue }
                        guard SkillGitHubSource.isComponent(name) else {
                            result.record("Invalid GitHub filename: \(name)", fileFailure: true); continue
                        }
                        let path = relative + [name]
                        children.append(type == "dir" ? .directory(path) : .file(path, item["download_url"] as? String))
                    }
                    // A stack preserves the previous depth-first request/write order.
                    pending.append(contentsOf: children.reversed())
                } catch {
                    result.record(error.localizedDescription)
                }
            case .file(let relative, let rawURL):
                let path = relative.joined(separator: "/")
                do {
                    guard let rawURL, let url = URL(string: rawURL),
                          ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
                        throw Failure.invalidDownloadURL(path)
                    }
                    let data = try await fetch(url, contents: false, retry: true, isCurrent: isCurrent)
                    try check(isCurrent)
                    try Self.commit(data, relative: relative, root: destination)
                    // Existing identical bytes count as successfully present too.
                    result.filesWritten += 1
                } catch {
                    result.record("Failed to download \(path): \(error.localizedDescription)", fileFailure: !(error is CancellationError))
                }
            }
        }
        return result
    }

    private func fetch(_ url: URL, contents: Bool, retry: Bool,
                       isCurrent: () -> Bool) async throws -> Data {
        var request = URLRequest(url: url)
        if contents { request.setValue("application/vnd.github.v3+json", forHTTPHeaderField: "Accept") }
        for attempt in 0..<(retry ? 2 : 1) {
            try check(isCurrent)
            do {
                let (data, response) = try await send(request)
                try check(isCurrent)
                guard let http = response as? HTTPURLResponse else { throw Failure.nonHTTP(url) }
                if retry ? (200..<300).contains(http.statusCode) : http.statusCode == 200 { return data }
                throw Failure.http(http.statusCode, url)
            } catch {
                try check(isCurrent)
                if error is CancellationError { throw error }
                if case Failure.http(let status, _) = error,
                   status != 403 && status != 429 && !(500..<600).contains(status) { throw error }
                guard retry && attempt == 0 else { throw error }
                try await sleep()
            }
        }
        throw CancellationError() // Every attempt returns or throws.
    }

    private func check(_ isCurrent: () -> Bool) throws {
        try Task.checkCancellation()
        if !isCurrent() { throw CancellationError() }
    }

    /// Writes one file below the skill folder `root`. The guest can write the skills folder, so
    /// containment is checked on the unresolved path: the skill folder and every folder between it
    /// and the file must be real folders (a link there, even an old one, is refused), the names
    /// are plain, and a link at the file's own name is replaced, never written through.
    private static func commit(_ data: Data, relative: [String], root: URL) throws {
        guard !relative.isEmpty, relative.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.contains("\0") }),
              !GuestFolderFile.isLink(root) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        guard !GuestFolderFile.isLink(root) else { throw CocoaError(.fileWriteInvalidFileName) }
        var directory = root.standardizedFileURL
        for component in relative.dropLast() {
            directory = directory.appendingPathComponent(component)
            guard !GuestFolderFile.isLink(directory) else { throw CocoaError(.fileWriteInvalidFileName) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard !GuestFolderFile.isLink(directory) else { throw CocoaError(.fileWriteInvalidFileName) }
        }
        let file = directory.appendingPathComponent(relative.last!)
        if GuestFolderFile.data(at: file) != data { try GuestFolderFile.write(data, to: file) }
    }
}
