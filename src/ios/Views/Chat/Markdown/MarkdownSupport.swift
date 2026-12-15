import Foundation
import UIKit

// Reconstructed from frozen public contracts. Session containment is delegated
// to the validated resolver introduced in the preceding correctness repair.
let imgLogger = AppLogger(category: "SenkoImage")
let responderLogger = AppLogger(category: "MarkdownResponder")

func encodeRawSenkoURL(_ destination: String) -> URL? {
    let prefix = "senko://"
    guard destination.hasPrefix(prefix) else { return URL(string: destination) }
    let pieces = String(destination.dropFirst(prefix.count)).components(separatedBy: "/")
    let escaped = pieces.map(percentEncodePathSegmentIdempotent).joined(separator: "/")
    return URL(string: prefix + escaped)
}

/// Percent-encodes one path segment. A segment that is already encoded comes back unchanged, because its
/// escapes are taken out before it is encoded.
func percentEncodePathSegmentIdempotent(_ seg: String) -> String {
    let plain = seg.removingPercentEncoding ?? seg
    return plain.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? seg
}

/// Attributes the renderer writes and the text view draws from.
extension NSAttributedString.Key {
    static let inlineCodeBackground = NSAttributedString.Key("senkoInlineCodeBackground")
    static let inlineCodeText = NSAttributedString.Key("senkoInlineCodeText")
    static let blockquoteDepth = NSAttributedString.Key("senkoBlockquoteDepth")
}

extension UIView {
    func nearestViewController() -> UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }

    func enclosingScrollView() -> UIScrollView? {
        var ancestor = superview
        while let current = ancestor {
            if let scroll = current as? UIScrollView { return scroll }
            ancestor = current.superview
        }
        return nil
    }
}

extension UIFont {
    func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        let combined = fontDescriptor.symbolicTraits.union(traits)
        guard let descriptor = fontDescriptor.withSymbolicTraits(combined) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

extension Array where Element == InlineNode {
    var plainText: String {
        var pending = Array(reversed())
        var text = ""
        while let current = pending.popLast() {
            switch current {
            case .text(let value), .code(let value), .html(let value), .inlineMath(let value):
                text.append(value)
            case .softBreak:
                text.append(" ")
            case .lineBreak:
                text.append("\n")
            case .emphasis(let children), .strong(let children), .strikethrough(let children),
                 .link(_, let children), .image(_, let children):
                pending.append(contentsOf: children.reversed())
            }
        }
        return text
    }
}

func resolveSenkoFileURLForNativeText(url: URL, sessionId: String?) -> URL? {
    guard url.scheme == "senko" else { return nil }
    let owner = sessionId ?? AIChatViewModel.activeSessionId
    return resolveSenkoFileURL(url: url, sessionID: owner)
}

/// A link that is not a `senko` link, checked before a picture, video or sound is read from it: a local file
/// (`file:`) passes the same chat-folder check as a `senko` link, so a reply cannot show another chat's files.
/// Nil when the file is refused; any other link comes back unchanged.
///
/// A `file:` link that climbs (`..`) or hides a separator in percent escapes is refused outright: its spelling
/// cannot be trusted to say where it leads. On the main thread a link spelled under the Files or iCloud storage
/// is let through without a filesystem call, which could block there; that verdict is only a first look, and
/// every reader checks again off the main thread with `checkedMediaLinkOffMain` before it reads.
func checkedMediaLinkForNativeText(_ url: URL, sessionId: String?) -> URL? {
    guard url.isFileURL else { return url }
    guard !isUntrustedFileLink(url) else { return nil }
    if Thread.isMainThread, isInProviderStorage(url.standardizedFileURL.path) { return url }
    return senkoFileURLWithinSessionBoundary(url, sessionID: sessionId ?? AIChatViewModel.activeSessionId)
}

/// The full check, every symlink resolved, for a reader about to open the file. Call it off the main thread.
func checkedMediaLinkOffMain(_ url: URL, sessionId: String?) -> URL? {
    guard url.isFileURL else { return url }
    guard !isUntrustedFileLink(url) else { return nil }
    return senkoFileURLWithinSessionBoundary(url, sessionID: sessionId ?? AIChatViewModel.activeSessionId)
}

/// A `file:` link with a `..` component or a percent-encoded slash or backslash.
private func isUntrustedFileLink(_ url: URL) -> Bool {
    let written = url.absoluteString.lowercased()
    if written.contains("%2f") || written.contains("%5c") { return true }
    return url.pathComponents.contains("..") || written.split(separator: "/").contains { $0 == ".." || $0 == "%2e%2e" }
}

/// Where Files and iCloud Drive keep what they show, as spelled on the device (with or without `/private`).
private let providerStorageRoots = ["/var/mobile/Library/Mobile Documents/", "/var/mobile/Library/CloudStorage/",
                                    "/private/var/mobile/Library/Mobile Documents/", "/private/var/mobile/Library/CloudStorage/"]

/// Whether the main thread's verdict on `url` was only a first look (a Files or iCloud link), so a reader must
/// run `checkedMediaLinkOffMain` before it opens the file.
func mediaLinkNeedsOffMainCheck(_ url: URL) -> Bool {
    url.isFileURL && isInProviderStorage(url.standardizedFileURL.path)
}

private func isInProviderStorage(_ path: String) -> Bool {
    providerStorageRoots.contains { path.hasPrefix($0) }
}
