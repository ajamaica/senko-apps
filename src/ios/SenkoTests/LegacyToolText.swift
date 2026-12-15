import Foundation
import UIKit

/// Independent output-text oracle reconstructed from frozen public observations.
enum LegacyToolText {
    static let lazyRenderChunkLines = 40
    static let lazyRenderInitialChunks = 5
    static let lazyRenderBatchChunks = 5
    static let lazyRenderInitialByteCap = 10240
    static let _shellURLDetector: NSDataDetector? = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue)
    static let _maxRenderedLineLength = 2000

    static func sanitizeForDisplay(_ text: String) -> String {
        let input = Array(text.unicodeScalars)
        var position = 0
        var clean = String.UnicodeScalarView()
        while position < input.count {
            let scalar = input[position]
            position += 1
            if scalar.value == 27 {
                guard position < input.count else { continue }
                let kind = input[position].value
                position += 1
                if kind == 91 {
                    while position < input.count {
                        let byte = input[position].value
                        position += 1
                        if (64...126).contains(byte) { break }
                    }
                } else if kind == 93 {
                    while position < input.count {
                        let byte = input[position].value
                        position += 1
                        if byte == 7 { break }
                        if byte == 27 && position < input.count && input[position].value == 92 {
                            position += 1
                            break
                        }
                    }
                }
            } else if scalar.value == 13 {
                continue
            } else if (scalar.value < 32 && scalar.value != 9 && scalar.value != 10)
                || (127...159).contains(scalar.value)
            {
                clean.append("�")
            } else {
                clean.append(scalar)
            }
        }
        let value = String(clean)
        let lines = value.components(separatedBy: "\n")
        guard lines.contains(where: { $0.utf16.count > _maxRenderedLineLength }) else { return value }
        var pieces: [String] = []
        for line in lines {
            if line.isEmpty {
                pieces.append("")
                continue
            }
            var segment = ""
            var width = 0
            for character in line {
                let next = String(character)
                let units = next.utf16.count
                if width > 0 && width + units > _maxRenderedLineLength {
                    pieces.append(segment)
                    segment = ""
                    width = 0
                }
                segment.append(character)
                width += units
            }
            pieces.append(segment)
        }
        return pieces.joined(separator: "\n") + (value.hasSuffix("\n") ? "\n" : "")
    }

    static func attributedShellLine(_ text: String) -> AttributedString {
        let value = sanitizeForDisplay(text)
        var result = AttributedString(value)
        let matches =
            _shellURLDetector?.matches(
                in: value, range: NSRange(value.startIndex..<value.endIndex, in: value)) ?? []
        for match in matches {
            guard let sourceRange = Range(match.range, in: value), let url = match.url else { continue }
            let spelling = value[sourceRange].lowercased()
            guard spelling.hasPrefix("http://") || spelling.hasPrefix("https://"),
                let start = AttributedString.Index(sourceRange.lowerBound, within: result),
                let end = AttributedString.Index(sourceRange.upperBound, within: result)
            else { continue }
            result[start..<end].link = url
            result[start..<end].uiKit.foregroundColor = UIColor(red: 1, green: 0.67, blue: 0.49, alpha: 1)
            result[start..<end].uiKit.underlineStyle = .single
        }
        return result
    }

    static func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let unit = bytes < 1_048_576 ? "KB" : "MB"
        let scale = bytes < 1_048_576 ? 1024.0 : 1048576.0
        return String(format: "%.1f %@", Double(bytes) / scale, unit)
    }

    static func trimmedErrorMessage(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.hasPrefix("Error: ") ? String(value.dropFirst(7)) : value
    }

    static func chunkedLines(_ text: String, chunkSize: Int = 40) -> [(id: Int, text: String)] {
        precondition(chunkSize > 0)
        let lines = sanitizeForDisplay(text).components(separatedBy: "\n")
        return stride(from: 0, to: lines.count, by: chunkSize).map { start in
            (id: start, text: lines[start..<min(start + chunkSize, lines.count)].joined(separator: "\n"))
        }
    }

    static func initialRevealCount(_ chunks: [(id: Int, text: String)]) -> Int {
        var bytes = 0
        var count = 0
        for chunk in chunks {
            if count == lazyRenderInitialChunks || bytes >= lazyRenderInitialByteCap { break }
            bytes += chunk.text.utf8.count
            count += 1
        }
        return count
    }

    static func liveChunkedLines(_ text: String, chunkSize: Int = 40, maxLines: Int = 500) -> [(
        id: Int, text: String
    )] {
        precondition(maxLines >= 0)
        let lines = sanitizeForDisplay(text).components(separatedBy: "\n")
        let start = max(0, lines.count - maxLines)
        let tail = lines.suffix(maxLines).joined(separator: "\n")
        return chunkedLines(tail, chunkSize: chunkSize).map { (id: $0.id + start, text: $0.text) }
    }

    static func chunkedDiffLines(_ text: String, prefix: String, chunkSize: Int = 40) -> [(
        id: Int, text: String
    )] {
        chunkedLines(text, chunkSize: chunkSize).map { chunk in
            (
                id: chunk.id,
                text: chunk.text.components(separatedBy: "\n").map { prefix + $0 }.joined(separator: "\n")
            )
        }
    }

    static func formatDuration(_ dur: TimeInterval) -> String {
        if dur < 1 { return String(format: "%.1fs", dur) }
        if dur < 60 { return String(format: "%.0fs", dur) }
        let seconds = Int(dur)
        return "\(seconds / 60)m \(seconds % 60)s"
    }
}
