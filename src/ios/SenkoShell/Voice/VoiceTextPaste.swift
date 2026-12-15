import Foundation

/// Text pasted into the voice panel: short text joins the transcript, long text becomes a file attachment.
enum VoiceTextPaste {
    enum Destination: Equatable {
        case append
        case file(URL)
    }

    /// Mostly English text is measured in words, anything else in characters.
    static func isLong(_ text: String) -> Bool {
        let asciiLetters = text.unicodeScalars.reduce(0) { $0 + (($1.isASCII && $1.properties.isAlphabetic) ? 1 : 0) }
        if asciiLetters * 2 > text.count {
            return text.split(whereSeparator: \.isWhitespace).count > 1_000
        }
        return text.count > 1_200
    }

    /// Writes long text for `hasFileHandler` hosts. A failed write falls back to appending, never to a missing file.
    static func destination(for text: String, hasFileHandler: Bool, write: (String) -> URL? = writeTemporaryFile) -> Destination {
        guard hasFileHandler, isLong(text), let url = write(text) else { return .append }
        return .file(url)
    }

    static func writeTemporaryFile(_ text: String) -> URL? {
        let name = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pasted_\(name).txt")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
