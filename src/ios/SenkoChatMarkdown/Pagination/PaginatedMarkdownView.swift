import SwiftUI

/// Shows a Markdown document, splitting very large ones into lazily rendered segments so a
/// single text view never exceeds the layer backing-store limits.
///
/// At or below the effective threshold the document is one `SelectableMarkdownView` in a
/// scroll view. Above it, a spinner shows while the document is split off the main thread,
/// then the segments render in a lazy stack. CJK-heavy text gets a lower threshold because it
/// costs more to lay out per character (the 40K-character Chinese watchdog kill).
struct PaginatedMarkdownView: View {
    let markdown: String

    nonisolated static let segmentTargetSize = 10_000
    nonisolated static let defaultThreshold = 50_000
    nonisolated static let cjkThreshold = 20_000
    /// CJK share of scalars above which `cjkThreshold` applies.
    nonisolated static let cjkRatioTrigger = 0.30

    @State private var segments: [String]?

    /// CJK scalars over all scalars, spaces and markup included. 0 for empty text.
    nonisolated static func cjkRatio(of text: String) -> Double {
        var total = 0
        var cjk = 0
        for scalar in text.unicodeScalars {
            total += 1
            if isCJK(scalar) { cjk += 1 }
        }
        return total == 0 ? 0 : Double(cjk) / Double(total)
    }

    /// The Character count above which the document is paginated.
    nonisolated static func effectiveThreshold(for text: String) -> Int {
        cjkRatio(of: text) > cjkRatioTrigger ? cjkThreshold : defaultThreshold
    }

    /// Called from `body` on main: the UTF-8 length bounds the Character count from above, so
    /// text up to the lower threshold is answered without a scan.
    nonisolated static func needsPagination(_ text: String) -> Bool {
        guard text.utf8.count > cjkThreshold else { return false }
        let threshold = effectiveThreshold(for: text)
        guard text.utf8.count > threshold else { return false }
        return text.count > threshold
    }

    nonisolated private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF,   // CJK Unified Ideographs
             0x3400...0x4DBF,   // Extension A
             0x3000...0x303F,   // CJK symbols and punctuation
             0x3040...0x309F,   // Hiragana
             0x30A0...0x30FF,   // Katakana
             0xAC00...0xD7AF,   // Hangul syllables
             0xFF00...0xFFEF:   // Half- and full-width forms
            return true
        default:
            return false
        }
    }

    var body: some View {
        Group {
            if !Self.needsPagination(markdown) {
                ScrollView {
                    SelectableMarkdownView(markdown: markdown)
                        .padding()
                }
            } else if let segments {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(segments.indices, id: \.self) { index in
                            SelectableMarkdownView(markdown: segments[index])
                                .padding(.horizontal)
                                .padding(.vertical, 4)
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    // style: exception (Markdown and code: a large Markdown document's preparing state)
                    ProgressView()
                    Text("Preparing large document…")
                        // style: exception (Markdown and code: a large Markdown document's preparing state)
                        .font(.footnote)
                        // style: exception (Markdown and code: a large Markdown document's preparing state)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: markdown) {
            segments = nil
            let text = markdown
            let split = await Task.detached(priority: .userInitiated) { () -> [String]? in
                guard Self.needsPagination(text) else { return nil }
                return splitMarkdownIntoSegments(text, targetSize: Self.segmentTargetSize)
            }.value
            guard let split, !Task.isCancelled else { return }
            segments = split
        }
    }
}
