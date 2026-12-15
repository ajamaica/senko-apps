import CryptoKit
import Foundation
import WebKit

/// What a web view may read through the app's `senko://` scheme, and the only
/// way any web view reads it. A web view belongs to one chat (passed when its
/// handler is made; never the globally active chat, never any other chat). It
/// reads that chat's `workspace` and `attachments` folders and the `shared`
/// folder; not `offloads` or `browser` (tool outputs, captures); memory and skills are the model's own
/// notes and no page needs them, mounted folders are the user's own: neither
/// is served. A `.` or `..` component, or an encoded slash, backslash or NUL,
/// refuses the address at every decoding depth; the file is reached without
/// following a link anywhere on the way (`SenkoOpenRecord.openWithoutFollowing`),
/// must be a regular file, and is read from that open descriptor.
enum SenkoWebResource {
    /// The chat folders pages read: what an agent-built page and its user's attachments
    /// use. Not `offloads` (tool outputs and exported cookie files) nor `browser`
    /// (screenshots and takeover captures), which no page needs.
    static let chatFolders: Set<String> = ["workspace", "attachments"]
    /// Set on a file the browser downloaded from a web page.
    static let downloadedMark = "com.usesenko.web-download"
    /// What such a file is never served as: a document or script that would run as the app's page.
    static let activeTypes: Set<String> = ["text/html", "image/svg+xml", "application/xml", "text/javascript", "application/wasm"]

    /// Whether a file is marked downloaded (or still downloading), without following a link.
    static func isDownloaded(_ file: URL) -> Bool {
        getxattr(file.path, downloadedMark, nil, 0, 0, XATTR_NOFOLLOW) >= 0 || isInFlight(file)
    }

    /// Marks a downloaded file as data.
    static func markDownloaded(_ file: URL) {
        _ = setxattr(file.path, downloadedMark, "1", 1, 0, XATTR_NOFOLLOW)
    }

    private static let inFlightLock = NSLock()
    nonisolated(unsafe) private static var inFlight: Set<String> = []

    /// A download's destination while it is in flight: served as data like a finished download.
    static func setInFlight(_ file: URL, _ flying: Bool) {
        let path = file.standardizedFileURL.path
        inFlightLock.withLock { if flying { inFlight.insert(path) } else { inFlight.remove(path) } }
    }

    static func isInFlight(_ file: URL) -> Bool {
        let path = file.standardizedFileURL.path
        return inFlightLock.withLock { inFlight.contains(path) }
    }

    /// Where a download is written while it runs: the chat's own folder, outside
    /// every folder a page can read. It is marked, then moved into place.
    static func partialFolder(forChat sid: String) -> URL {
        SenkoPaths.sessionsRoot.appendingPathComponent(sid, isDirectory: true).appendingPathComponent(".downloading", isDirectory: true)
    }
    static let sharedFolder = "shared"

    enum Failure: Error, Equatable { case refused, missing }

    struct Resource {
        let data: Data
        let mimeType: String
        let textEncoding: String?
        let file: URL
    }

    /// The chat a file belongs to by where it lies: the chat whose folder holds it.
    static func owningChat(of file: URL) -> String? {
        let base = SenkoPaths.sessionsRoot.standardizedFileURL.path + "/"
        let path = file.standardizedFileURL.path
        guard path.hasPrefix(base), let sid = path.dropFirst(base.count).split(separator: "/").first.map(String.init),
              SenkoFsRouter.isValidSession(sid) else { return nil }
        return sid
    }

    /// The `senko://` address a chat page is loaded from: its chat's folder
    /// (or the shared folder) as host, its path below it. Nil for any other file.
    /// Pages load from here, not as `file://`, so their own relative files,
    /// `fetch` of them, modules and media are served by the confined handler
    /// and no file-access flag is needed.
    static func address(of file: URL) -> URL? {
        let path = file.standardizedFileURL.path
        var places: [(String, URL)] = [(sharedFolder, SenkoPaths.shared)]
        if let sid = owningChat(of: file) { places += chatFolders.sorted().map { ($0, SenkoPaths.session(sid, $0)) } }
        for (host, base) in places {
            let prefix = base.standardizedFileURL.path + "/"
            guard path.hasPrefix(prefix) else { continue }
            var components = URLComponents()
            components.scheme = "senko"
            components.host = host
            components.path = "/" + path.dropFirst(prefix.count)
            return components.url
        }
        return nil
    }

    /// Whether no component of the address's path is `.` or `..`, and no
    /// encoded slash, backslash or NUL hides in one, however often it is decoded.
    static func isPlainPath(_ url: URL) -> Bool {
        guard var current = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath else { return false }
        for _ in 0..<6 {
            for component in current.split(separator: "/", omittingEmptySubsequences: true) {
                let name = component.removingPercentEncoding ?? String(component)
                if name == "." || name == ".." || name.contains("/") || name.contains("\\") || name.contains("\u{0}") { return false }
            }
            guard let next = current.removingPercentEncoding, next != current else { return true }
            current = next
        }
        return false
    }

    /// The file and the root its walk starts from, for an address of `sessionID`'s chat.
    static func location(of url: URL, sessionID: String?) -> [(file: URL, root: URL)] {
        guard url.scheme?.lowercased() == "senko", let host = url.host?.lowercased(), url.user == nil, url.password == nil,
              isPlainPath(url) else { return [] }
        let root: URL, base: URL
        if host == sharedFolder {
            root = SenkoPaths.shared
            base = SenkoPaths.shared
        } else if chatFolders.contains(host), let sid = sessionID, SenkoFsRouter.isValidSession(sid) {
            // Walked from the chat's own folder, so the folder's name is checked too.
            root = SenkoPaths.sessionsRoot.appendingPathComponent(sid, isDirectory: true)
            base = SenkoPaths.session(sid, host)
        } else { return [] }
        return SenkoURLPathDecoding.subPathCandidates(for: url).compactMap { subpath in
            let names = subpath.split(separator: "/").map(String.init)
            guard !names.isEmpty, !names.contains(where: { $0 == "." || $0 == ".." }) else { return nil }
            return (base.appendingPathComponent(names.joined(separator: "/")), root)
        }
    }

    /// The bytes of the file an address names for `sessionID`'s chat.
    static func read(_ url: URL, sessionID: String?) -> Result<Resource, Failure> {
        let places = location(of: url, sessionID: sessionID)
        guard !places.isEmpty else { return .failure(.refused) }
        var outcome = Failure.missing
        for place in places {
            switch SenkoOpenRecord.openWithoutFollowing(place.file, roots: [place.root]) {
            case .failure(.missing): continue
            case .failure: outcome = .refused; continue
            case .success(let (descriptor, info)):
                defer { _ = Darwin.close(descriptor) }
                guard let data = readAll(descriptor, size: Int(info.st_size)) else { return .failure(.refused) }
                var type = SenkoURLSchemeHandler.mimeType(forExtension: place.file.pathExtension)
                if activeTypes.contains(type), fgetxattr(descriptor, downloadedMark, nil, 0, 0, 0) >= 0 || isInFlight(place.file) {
                    type = "text/plain"
                }
                return .success(Resource(data: data, mimeType: type, textEncoding: SenkoURLSchemeHandler.isText(type) ? "utf-8" : nil,
                                         file: place.file))
            }
        }
        return .failure(outcome)
    }

    /// The most a page gets in one response.
    static let readLimit = 256 * 1024 * 1024

    /// The open file's bytes, read from the descriptor (not mapped: a file cut
    /// short while it is read gives fewer bytes, never a crash), at most `readLimit`.
    private static func readAll(_ descriptor: Int32, size: Int) -> Data? {
        guard size <= readLimit else { return nil }
        var data = Data()
        data.reserveCapacity(size)
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while data.count < readLimit {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, min($0.count, readLimit - data.count)) }
            if count < 0 { if errno == EINTR { continue }; return nil }
            if count == 0 { break }
            data.append(contentsOf: buffer[0..<count])
        }
        return data
    }
}

/// The website data of local previews: never the browser's (its cookies and
/// storage). A chat's pages share one persistent store of their own, so an
/// agent-built app keeps its `localStorage` across reopens; a local page outside
/// any chat gets a store that lasts only while it is shown.
enum PreviewDataStore {
    /// A stable identifier per chat, derived from its id.
    static func identifier(forChat sid: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(("senko-preview-store:" + sid).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50 // a name-based UUID
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    @MainActor static func store(forPageAt file: URL) -> WKWebsiteDataStore {
        guard let sid = SenkoWebResource.owningChat(of: file) else { return .nonPersistent() }
        return WKWebsiteDataStore(forIdentifier: identifier(forChat: sid))
    }

    /// The removals in flight, one after another: WebKit is asked for one store at a time.
    @MainActor private static var removals: Task<Void, Never>?

    /// A deleted chat's store goes with it (its pages' cookies and storage).
    /// Done only when WebKit no longer lists the store: it refuses while a web
    /// view still uses the store, and can list it for a while after a removal it
    /// reported as done, so it is asked again, with growing waits (0.5 s up to
    /// 8 s, about 30 s in all), until the store is gone.
    @MainActor static func remove(forChat sid: String) {
        let id = identifier(forChat: sid)
        #if DEBUG
        removalQueued?(id)
        #endif
        let previous = removals
        removals = Task { @MainActor in
            await previous?.value
            // The class-level listing/removal APIs don't initialize WebKit's
            // main run loop. Deleting before the first preview/browser opens
            // otherwise crashes in WebsiteDataStoreIO when it dispatches back.
            _ = WKWebsiteDataStore.default()
            guard await WKWebsiteDataStore.allDataStoreIdentifiers.contains(id) else { return }
            for attempt in 0..<removalAttempts {
                try? await WKWebsiteDataStore.remove(forIdentifier: id)
                // Gone, or never made: done.
                guard await WKWebsiteDataStore.allDataStoreIdentifiers.contains(id) else { return }
                if attempt == removalAttempts - 1 {
                    AppLogger(category: "Browser").warning("Preview store of a deleted chat not removed")
                    return
                }
                try? await Task.sleep(nanoseconds: UInt64(min(0.5 * pow(2, Double(attempt)), 8) * 1_000_000_000))
            }
        }
    }

    static let removalAttempts = 8

    #if DEBUG
    /// Tests: told each store a removal is queued for.
    @MainActor static var removalQueued: ((UUID) -> Void)?
    #endif
}

/// The `senko://` scheme for one web view, bound to the chat it belongs to.
final class SenkoURLSchemeHandler: NSObject, WKURLSchemeHandler, @unchecked Sendable {
    private let session: () -> String?

    /// `session` names the chat the web view belongs to, read on each request.
    init(session: @escaping () -> String?) { self.session = session }
    convenience init(sessionID: String?) { self.init(session: { sessionID }) }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let requestURL = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(Self.failure(258, "invalid senko URL"))
            return
        }
        // Only a senko:// page reads senko:// resources: a web or file page cannot
        // load, embed or fetch them (`mainDocumentURL` is the top frame's document).
        // No main document known: refused too.
        guard Self.allowsRequest(mainDocument: urlSchemeTask.request.mainDocumentURL) else {
            urlSchemeTask.didFailWithError(Self.failure(257, "not readable from a page"))
            return
        }
        switch Self.load(requestURL, sessionID: session()) {
        case .failure(let error):
            urlSchemeTask.didFailWithError(error)
        case .success(let payload):
            // A byte range when asked (media seeking), else the whole file.
            var headers = ["Content-Type": payload.1 + (payload.2.map { "; charset=\($0)" } ?? ""),
                           "Accept-Ranges": "bytes", "Cache-Control": "no-store",
                           // The type is final (a downloaded file's text/plain is never sniffed into a
                           // script or page), and no other origin embeds the response.
                           "X-Content-Type-Options": "nosniff", "Cross-Origin-Resource-Policy": "same-origin"]
            var status = 200
            var body = payload.0
            if let asked = urlSchemeTask.request.value(forHTTPHeaderField: "Range") {
                guard let range = Self.byteRange(asked, count: payload.0.count) else {
                    urlSchemeTask.didFailWithError(Self.failure(257, "range not satisfiable"))
                    return
                }
                status = 206
                body = payload.0.subdata(in: range)
                headers["Content-Range"] = "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(payload.0.count)"
            }
            headers["Content-Length"] = String(body.count)
            let response = HTTPURLResponse(url: requestURL, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(body)
            urlSchemeTask.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        // Loading and delivery complete synchronously; no pending operation exists.
    }

    /// Whether a request may be served: only for a known top document of the app's scheme.
    static func allowsRequest(mainDocument: URL?) -> Bool {
        mainDocument?.scheme?.lowercased() == "senko"
    }

    /// `bytes=a-b`, `bytes=a-` or `bytes=-n` within `count` bytes; nil when not satisfiable.
    static func byteRange(_ header: String, count: Int) -> Range<Int>? {
        let value = header.trimmingCharacters(in: .whitespaces).lowercased()
        guard value.hasPrefix("bytes="), count > 0 else { return nil }
        let spec = value.dropFirst(6).split(separator: ",").first.map(String.init) ?? ""
        let ends = spec.split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard ends.count == 2 else { return nil }
        if ends[0].isEmpty {
            guard let suffix = Int(ends[1]), suffix > 0 else { return nil }
            return max(0, count - suffix)..<count
        }
        guard let start = Int(ends[0]), start < count else { return nil }
        let end = ends[1].isEmpty ? count - 1 : min(Int(ends[1]) ?? -1, count - 1)
        guard end >= start else { return nil }
        return start..<(end + 1)
    }

    static func load(_ url: URL, sessionID: String?) -> Result<(Data, String, String?), NSError> {
        switch SenkoWebResource.read(url, sessionID: sessionID) {
        case .success(let resource): return .success((resource.data, resource.mimeType, resource.textEncoding))
        case .failure(.missing): return .failure(failure(260, "file does not exist"))
        case .failure(.refused): return .failure(failure(257, "not readable from a page"))
        }
    }

    static func mimeType(forExtension ext: String) -> String {
        resourceTypes[ext.lowercased()] ?? "application/octet-stream"
    }

    static func isText(_ mime: String) -> Bool {
        if mime.hasPrefix("text/") { return true }
        return ["application/json", "application/xml", "image/svg+xml"].contains(mime)
    }

    private static func failure(_ code: Int, _ description: String) -> NSError {
        NSError(domain: NSCocoaErrorDomain, code: code, userInfo: [NSLocalizedDescriptionKey: description])
    }

    // Standard media types observed through the public extension lookup.
    private static let resourceTypes: [String: String] = [
        "css": "text/css",
        "csv": "text/csv",
        "gif": "image/gif",
        "htm": "text/html",
        "html": "text/html",
        "ico": "image/x-icon",
        "jpeg": "image/jpeg",
        "jpg": "image/jpeg",
        "js": "text/javascript",
        "json": "application/json",
        "log": "text/plain",
        "md": "text/markdown",
        "mjs": "text/javascript",
        "mp3": "audio/mpeg",
        "mp4": "video/mp4",
        "pdf": "application/pdf",
        "png": "image/png",
        "svg": "image/svg+xml",
        "ttf": "font/ttf",
        "txt": "text/plain",
        "wasm": "application/wasm",
        "webm": "video/webm",
        "webp": "image/webp",
        "woff": "font/woff",
        "woff2": "font/woff2",
        "xml": "application/xml",
    ]
}

extension BrowserUseManager {
    nonisolated static let printMessageHandlerName = "senkoPrint"

    nonisolated static func printBridgeScript() -> WKUserScript {
        let bridge = """
        window.print = function () {
            try {
                window.webkit.messageHandlers["\(printMessageHandlerName)"].postMessage(null);
            } catch (failure) {
                // Printing remains callable when the native bridge is unavailable.
            }
        };
        """
        return WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }
}
