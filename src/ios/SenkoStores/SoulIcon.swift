import Foundation
import SwiftUI
import UIKit

/// The stored image form of a soul icon: a square PNG data URI, at most 96 px
/// a side and 64 KiB of text (Android's `SoulIcon.MAX_DATA_URI_CHARS`).
enum SoulIconImage {
    enum EncodeError: Error { case unreadable, tooLarge }

    static let maxPixels: CGFloat = 96
    /// The point size previews draw the icon at.
    static let renderPoints: CGFloat = 48
    static let pngPrefix = "data:image/png;base64,"

    static func isDataURI(_ value: String) -> Bool {
        value.hasPrefix("data:image/")
    }

    /// Centre-crops to a square, scales down to 96 px (never up) and encodes
    /// a PNG data URI. Opaque images are fine.
    static func encode(_ image: UIImage) -> Result<String, EncodeError> {
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        let shorter = min(width, height)
        guard shorter >= 1 else { return .failure(.unreadable) }
        let side = min(maxPixels, shorter.rounded(.down))
        let factor = side / shorter
        let drawn = CGSize(width: width * factor, height: height * factor)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2,
                                  width: drawn.width, height: drawn.height))
        }
        guard let png = rendered.pngData() else { return .failure(.unreadable) }
        let uri = pngPrefix + png.base64EncodedString()
        return uri.count <= SoulIconSource.maxStoredChars ? .success(uri) : .failure(.tooLarge)
    }

    private static let decoded = NSCache<NSString, UIImage>()

    /// The image a stored data URI holds, cached by value.
    static func image(from value: String) -> UIImage? {
        guard isDataURI(value) else { return nil }
        if let hit = decoded.object(forKey: value as NSString) { return hit }
        guard let comma = value.firstIndex(of: ","),
              let data = Data(base64Encoded: String(value[value.index(after: comma)...]), options: .ignoreUnknownCharacters),
              let image = UIImage(data: data) else { return nil }
        decoded.setObject(image, forKey: value as NSString)
        return image
    }
}

/// Turns whatever the agent passes as `soul.icon` (data URI, bare base64,
/// `senko://` link, local path or web address) into the stored form.
enum SoulIconSource {
    enum Failure: LocalizedError {
        case tooLarge, notAnImage, unreadable, notFound, outsideAllowedDirectories, badURL, blockedHost
        case httpStatus(Int)
        case network(String)
        case storedTooLarge

        var errorDescription: String? {
            switch self {
            case .tooLarge: return "the image is too large (8 MB at most)"
            case .notAnImage: return "the data is not an image"
            case .unreadable: return "the image data could not be read"
            case .notFound: return "no file at that path"
            case .outsideAllowedDirectories: return "the file is outside the skills, memory, shared and session folders"
            case .badURL: return "the address is not a valid URL"
            case .blockedHost: return "that host is on the local network or the device itself"
            case .httpStatus(let status): return "the server answered HTTP \(status)"
            case .network(let reason): return "the download failed: \(reason)"
            case .storedTooLarge: return "the encoded icon is over \(SoulIconSource.maxStoredChars) characters"
            }
        }
    }

    /// Longest inline base64 argument accepted.
    static let maxInlineBase64Chars = 12 * 1024 * 1024
    /// Largest source image accepted, after decoding.
    static let maxSourceBytes = 8 * 1024 * 1024
    /// Longest stored data URI (shared with Android).
    static let maxStoredChars = 64 * 1024
    static let downloadTimeout: TimeInterval = 15

    private static let base64Alphabet = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")

    /// True for values that name an image rather than being an emoji.
    static func looksLikeImageSource(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["data:", "senko://", "http://", "https://", "/", "~/"] where value.hasPrefix(prefix) {
            return true
        }
        return value.count > 64 && value.unicodeScalars.allSatisfy { base64Alphabet.contains($0) }
    }

    /// Loopback, link-local, private and carrier-grade NAT addresses, and
    /// `localhost`/`.local` names.
    static func isBlockedHost(_ raw: String) -> Bool {
        var host = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.hasSuffix(".") { host.removeLast() }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") { return true }
        if host.contains(":") {
            var v6 = in6_addr()
            guard inet_pton(AF_INET6, host, &v6) == 1 else { return host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe80:") }
            let bytes = withUnsafeBytes(of: v6) { Array($0) }
            if bytes.allSatisfy({ $0 == 0 }) { return true }                                    // ::
            if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true }          // ::1
            if bytes[0] & 0xFE == 0xFC { return true }                                          // fc00::/7
            if bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80 { return true }                      // fe80::/10
            if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF { // ::ffff:a.b.c.d
                return isBlockedIPv4(Array(bytes[12..<16]))
            }
            return false
        }
        var v4 = in_addr()
        guard inet_pton(AF_INET, host, &v4) == 1 else { return false }
        return isBlockedIPv4(withUnsafeBytes(of: v4) { Array($0) })
    }

    private static func isBlockedIPv4(_ octets: [UInt8]) -> Bool {
        let (a, b) = (octets[0], octets[1])
        return a == 0 || a == 10 || a == 127
            || (a == 169 && b == 254)
            || (a == 172 && (16...31).contains(b))
            || (a == 192 && b == 168)
            || (a == 100 && (64...127).contains(b))
    }

    /// Resolves an image source and re-encodes it like the Settings picker does.
    /// `sessionID` is the chat that asks: its files, never the foreground chat's.
    static func resolveToDataURI(_ raw: String, sessionID: String? = nil) async throws -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let data: Data
        if value.hasPrefix("data:") {
            guard let comma = value.firstIndex(of: ","),
                  value[..<comma].lowercased().hasSuffix(";base64") else { throw Failure.unreadable }
            data = try decodeBase64(String(value[value.index(after: comma)...]))
        } else if value.hasPrefix("senko://") {
            guard let url = URL(string: value) else { throw Failure.badURL }
            // The agent's own chat files and the shared folder, confined like a page's reads.
            switch SenkoWebResource.read(url, sessionID: sessionID) {
            case .success(let resource): data = resource.data
            case .failure: throw Failure.notFound
            }
        } else if value.hasPrefix("http://") || value.hasPrefix("https://") {
            data = try await download(value)
        } else if value.hasPrefix("/") || value.hasPrefix("~/") {
            data = try readLocal(try allowedFile(value, sessionId: sessionID))
        } else {
            data = try decodeBase64(value)
        }
        guard let image = UIImage(data: data) else { throw Failure.notAnImage }
        switch SoulIconImage.encode(image) {
        case .success(let uri): return uri
        case .failure(.tooLarge): throw Failure.storedTooLarge
        case .failure: throw Failure.notAnImage
        }
    }

    private static func decodeBase64(_ payload: String) throws -> Data {
        guard payload.count <= maxInlineBase64Chars else { throw Failure.tooLarge }
        guard let data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters), !data.isEmpty else {
            throw Failure.unreadable
        }
        guard data.count <= maxSourceBytes else { throw Failure.tooLarge }
        return data
    }

    private static func readLocal(_ url: URL) throws -> Data {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { throw Failure.notFound }
        let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0
        guard size <= maxSourceBytes else { throw Failure.tooLarge }
        guard let data = try? Data(contentsOf: url) else { throw Failure.unreadable }
        return data
    }

    /// A host file inside the skills, memory or shared folders, or the active
    /// session's folder, after resolving symlinks. Guest `/var/senko/…` paths
    /// are mapped to their host folders first.
    private static func allowedFile(_ path: String, sessionId: String?) throws -> URL {
        var expanded = path.hasPrefix("~/") ? (path as NSString).expandingTildeInPath : path
        var guestRoots: [(String, URL)] = [
            (SenkoPaths.Guest.skills, SenkoPaths.skills),
            (SenkoPaths.Guest.memory, SenkoPaths.memory),
            (SenkoPaths.Guest.shared, SenkoPaths.shared),
        ]
        if let sessionId {
            for (guest, folder) in [(SenkoPaths.Guest.attachments, "attachments"), (SenkoPaths.Guest.offloads, "offloads"),
                                    (SenkoPaths.Guest.workspace, "workspace"), (SenkoPaths.Guest.browser, "browser")] {
                guestRoots.append((guest, SenkoPaths.session(sessionId, folder)))
            }
        }
        for (guest, host) in guestRoots where expanded == guest || expanded.hasPrefix(guest + "/") {
            expanded = host.path + expanded.dropFirst(guest.count)
            break
        }

        var roots = [SenkoPaths.skills, SenkoPaths.memory, SenkoPaths.shared]
        if let sessionId { roots.append(SenkoPaths.sessionsRoot.appendingPathComponent(sessionId, isDirectory: true)) }
        let candidate = URL(fileURLWithPath: expanded).standardizedFileURL.resolvingSymlinksInPath()
        let inside = roots.contains { root in
            let base = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
            return candidate.pathComponents.count > base.count && candidate.pathComponents.starts(with: base)
        }
        guard inside else { throw Failure.outsideAllowedDirectories }
        return candidate
    }

    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard let host = request.url?.host, ["http", "https"].contains(request.url?.scheme?.lowercased() ?? ""),
                  !SoulIconSource.isBlockedHost(host) else { return nil }
            return request
        }
    }

    private static func download(_ address: String) async throws -> Data {
        guard let url = URL(string: address), let host = url.host, !host.isEmpty else { throw Failure.badURL }
        guard !isBlockedHost(host) else { throw Failure.blockedHost }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = downloadTimeout
        configuration.timeoutIntervalForResource = downloadTimeout
        let session = URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(from: url)
        } catch {
            throw Failure.network(error.localizedDescription)
        }
        if let final = response.url?.host, isBlockedHost(final) { throw Failure.blockedHost }
        guard let http = response as? HTTPURLResponse else { throw Failure.network("no HTTP response") }
        guard (200..<300).contains(http.statusCode) else {
            // A redirect to a refused host stops on the 3xx itself.
            if (300..<400).contains(http.statusCode) { throw Failure.blockedHost }
            throw Failure.httpStatus(http.statusCode)
        }
        guard data.count <= maxSourceBytes else { throw Failure.tooLarge }
        return data
    }
}

/// Draws a soul icon: an image clipped to a continuous rounded square, an
/// emoji, or the Senko mark when there is no icon.
struct SoulIconView: View {
    let icon: String
    let size: CGFloat

    init(icon: String, size: CGFloat) {
        self.icon = icon
        self.size = size
    }

    /// 22% of the side.
    static func cornerRadius(for size: CGFloat) -> CGFloat { size * 0.22 }

    var body: some View {
        Group {
            if let image = SoulIconImage.image(from: icon) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius(for: size), style: .continuous))
            } else if icon.isEmpty || SoulIconImage.isDataURI(icon) {
                Image("SenkoMark").renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size * 0.8, height: size * 0.8)
            } else {
                Text(icon)
                    // style: exception (Brand marks and mascot: the assistant's own avatar emoji from SOUL.md, drawn to fill its avatar frame)
                    .font(.system(size: size * 0.8))
                    // style: exception (Brand marks and mascot: the SOUL.md avatar emoji shrinks to stay whole inside its avatar frame)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The assistant's display name from `SOUL.md`, following edits live.
struct AssistantSoulName: View {
    @State private var name = AssistantSoulName.current()

    static func current() -> String {
        let trimmed = SoulStore.cachedMetadata.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Senko" : trimmed
    }

    var body: some View {
        Text(name)
            .onReceive(NotificationCenter.default.publisher(for: .soulMdChanged)) { _ in
                name = Self.current()
            }
    }
}
