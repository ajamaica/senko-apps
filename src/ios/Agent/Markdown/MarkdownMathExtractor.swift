import Foundation

/// Protect formulas before cmark parsing and restore their nodes afterward.
enum MarkdownMathExtractor {
    struct MathSpan {
        let placeholder: String
        let latex: String
        let isBlock: Bool
    }

    static func extract(from markdown: String) -> (String, [MathSpan]) {
        guard mayHoldMath(markdown) else { return (markdown, []) }
        var scanner = Scanner(markdown)
        return scanner.read()
    }

    /// A formula opens with `$`, `\(` or `\[`. Text with none of them comes out of the scanner as it went in,
    /// one character at a time, and a reply is scanned whole each time more of it is drawn.
    private static func mayHoldMath(_ markdown: String) -> Bool {
        var escaped = false
        for byte in markdown.utf8 {
            if byte == UInt8(ascii: "$") { return true }
            if escaped, byte == UInt8(ascii: "(") || byte == UInt8(ascii: "[") { return true }
            escaped = byte == UInt8(ascii: "\\")
        }
        return false
    }

    private struct Scanner {
        let code: CodeRegions
        let mask: [Bool]
        let closers: [Character: [Int]]
        var cursor = 0
        var output = ""
        var spans: [MathSpan] = []
        var chars: [Character] { code.chars }

        init(_ source: String) {
            code = CodeRegions(source)
            mask = code.mask()
            var positions: [Character: [Int]] = [:]
            for index in code.chars.indices.dropLast() where !mask[index] {
                let first = code.chars[index], second = code.chars[index + 1]
                if (first == "\\" && (second == "]" || second == ")")) ||
                    (first == "$" && second == "$") {
                    positions[second, default: []].append(index)
                }
            }
            closers = positions
            output.reserveCapacity(source.utf8.count)
        }

        mutating func read() -> (String, [MathSpan]) {
            while cursor < chars.count {
                if let region = code.region(at: cursor, carriageReturnClosesFence: false) {
                    copy(until: region.end)
                    continue
                }
                let first = chars[cursor]
                let next = cursor + 1 < chars.count ? chars[cursor + 1] : nil
                if first == "\\", next == "$" {
                    copy(until: cursor + 2)
                } else if first == "\\", next == "[" || next == "(",
                          let end = closer(next == "[" ? "]" : ")") {
                    emit(end: end, width: 2, display: next == "[")
                } else if first == "$", next == "$", let end = closer("$"),
                          Self.displayBody(stripBlockquoteMarkers(String(chars[(cursor + 2)..<end]))) {
                    emit(end: end, width: 2, display: true)
                } else if first == "$", let next, next != "$", next != " ",
                          let end = singleCloser(), Self.inlineBody(String(chars[(cursor + 1)..<end])) {
                    emit(end: end, width: 1, display: false)
                } else {
                    copy(until: cursor + 1)
                }
            }
            return (output, spans)
        }

        mutating func copy(until end: Int) {
            output.append(contentsOf: chars[cursor..<end])
            cursor = end
        }

        mutating func emit(end: Int, width: Int, display: Bool) {
            let body = String(chars[(cursor + width)..<end])
            let span = MathSpan(placeholder: "\u{FFFC}MATH\(spans.count)\u{FFFC}",
                                latex: display ? stripBlockquoteMarkers(body) : body, isBlock: display)
            spans.append(span)
            output.append(span.placeholder)
            cursor = end + width
        }

        func closer(_ kind: Character) -> Int? {
            let positions = closers[kind] ?? []
            var low = 0, high = positions.count
            while low < high {
                let middle = low + (high - low) / 2
                if positions[middle] < cursor + 2 { low = middle + 1 } else { high = middle }
            }
            return low < positions.count ? positions[low] : nil
        }

        func singleCloser() -> Int? {
            var index = cursor + 1
            while index < chars.count {
                let char = chars[index]
                if char == "\\", index + 1 < chars.count {
                    index += 2
                    continue
                }
                let followedByDigit = index + 1 < chars.count &&
                    chars[index + 1].isASCII && chars[index + 1].isNumber
                if char == "$", chars[index - 1] != " ", !mask[index], !followedByDigit { return index }
                if char == "\n" { return nil }
                index += 1
            }
            return nil
        }

        static let displayGlyphs: Set<Character> = ["\\", "^", "_", "{", "}", "&", "=", "∫", "∑", "∏", "√"]
        static let inlineGlyphs: Set<Character> = ["\\", "^", "_", "{", "}", "∫", "∑", "∏", "√", "+", "-", "=", "<", ">"]

        static func displayBody(_ text: String) -> Bool {
            guard text.contains("\n") else { return true }
            let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty,
                  !body.components(separatedBy: "\n").contains(where: {
                      $0.trimmingCharacters(in: .whitespaces).isEmpty
                  }) else { return false }
            return text.contains(where: displayGlyphs.contains)
        }

        static func inlineBody(_ text: String) -> Bool {
            guard let first = text.first, let last = text.last else { return false }
            let formula = text.contains(where: inlineGlyphs.contains) ||
                (!first.isNumber && !first.isWhitespace && !last.isWhitespace &&
                    ((text.count <= 30 && text.allSatisfy { $0.isLetter || $0.isNumber }) || text.count > 2))
            guard formula else { return false }
            let chars = Array(text)
            var pipes = 0
            for index in chars.indices where chars[index] == "|" {
                if index > 0 && chars[index - 1] == "\\" { continue }
                pipes += 1
                if (index > 0 && chars[index - 1].isWhitespace) ||
                    (index + 1 < chars.count && chars[index + 1].isWhitespace) { return false }
            }
            return pipes.isMultiple(of: 2)
        }
    }

    /// One recognizer serves both passes, retaining their historical CR difference.
    /// Character indexing is intentional: CRLF and composed Unicode stay graphemes.
    private struct CodeRegions {
        let chars: [Character]
        let tickClosers: [Int: Int]

        init(_ text: String) {
            chars = Array(text)
            var runs: [(start: Int, width: Int)] = []
            var index = 0
            while index < chars.count {
                if chars[index] != "`" { index += 1; continue }
                let start = index
                repeat { index += 1 } while index < chars.count && chars[index] == "`"
                runs.append((start, index - start))
            }
            var next: [Int: Int] = [:], closing: [Int: Int] = [:]
            for run in runs.reversed() {
                closing[run.start] = next[run.width]
                next[run.width] = run.start + run.width
            }
            tickClosers = closing
        }

        func runEnd(_ start: Int) -> Int {
            var end = start + 1
            while end < chars.count && chars[end] == chars[start] { end += 1 }
            return end
        }

        func lineStart(_ at: Int, carriageReturn: Bool) -> Bool {
            at == 0 || chars[at - 1] == "\n" || (carriageReturn && chars[at - 1] == "\r")
        }

        func afterLine(_ start: Int) -> Int {
            var end = start
            while end < chars.count && chars[end] != "\n" { end += 1 }
            return min(end + 1, chars.count)
        }

        func region(at start: Int, carriageReturnClosesFence: Bool) -> (end: Int, matched: Bool)? {
            let char = chars[start]
            guard char == "`" || (char == "~" && lineStart(start, carriageReturn: true)) else { return nil }
            let end = runEnd(start), width = end - start
            if width >= 3 && lineStart(start, carriageReturn: true) {
                var next = afterLine(start)
                while next < chars.count {
                    if chars[next] == char && lineStart(next, carriageReturn: carriageReturnClosesFence) &&
                        runEnd(next) - next >= width { return (afterLine(next), true) }
                    next += 1
                }
                return (chars.count, true)
            }
            guard char == "`" else { return nil }
            return tickClosers[start].map { ($0, true) } ?? (end, false)
        }

        func mask() -> [Bool] {
            var result = [Bool](repeating: false, count: chars.count)
            var index = 0
            while index < chars.count {
                guard let region = region(at: index, carriageReturnClosesFence: true) else { index += 1; continue }
                if region.matched {
                    for position in index..<region.end { result[position] = true }
                }
                index = region.end
            }
            return result
        }
    }

    static func stripBlockquoteMarkers(_ latex: String) -> String {
        guard latex.contains("\n") else { return latex }
        var lines = latex.components(separatedBy: "\n")
        var marked = false
        for index in lines.indices.dropFirst() {
            let line = Array(lines[index])
            var start = 0
            while start < min(3, line.count) && line[start] == " " { start += 1 }
            if start == line.count { continue }
            guard line[start] == ">" else { return latex }
            marked = true
            start += 1
            if start < line.count && line[start] == " " { start += 1 }
            lines[index] = String(line[start...])
        }
        return marked ? lines.joined(separator: "\n") : latex
    }

    static func restore(blocks: [BlockNode], spans: [MathSpan]) -> [BlockNode] {
        Restoration(spans).blocks(blocks)
    }

    private struct Restoration {
        let displayBodies: Set<String>
        let matcher: PlaceholderIndex

        init(_ source: [MathSpan]) {
            displayBodies = Set(source.filter(\.isBlock).map(\.latex))
            matcher = PlaceholderIndex(Dictionary(uniqueKeysWithValues: source.map { ($0.placeholder, $0) }))
        }

        func blocks(_ nodes: [BlockNode]) -> [BlockNode] { nodes.map(block) }

        func block(_ node: BlockNode) -> BlockNode {
            switch node {
            case .paragraph(let content):
                let restored = inlines(content)
                let significant = restored.filter {
                    switch $0 {
                    case .text(let text): return !text.trimmingCharacters(in: .whitespaces).isEmpty
                    case .softBreak, .lineBreak: return false
                    default: return true
                    }
                }
                // Promotion historically follows the formula body, even when
                // another inline span has the same body as a display span.
                if significant.count == 1, case .inlineMath(let body) = significant[0],
                   displayBodies.contains(body) { return .mathBlock(content: body) }
                return .paragraph(content: restored)
            case .heading(let level, let content): return .heading(level: level, content: inlines(content))
            case .blockquote(let children): return .blockquote(children: blocks(children))
            case .bulletedList(let tight, let items):
                return .bulletedList(isTight: tight, items: items.map { RawListItem(children: blocks($0.children)) })
            case .numberedList(let tight, let start, let items):
                return .numberedList(isTight: tight, start: start, items: items.map { RawListItem(children: blocks($0.children)) })
            case .taskList(let tight, let items):
                return .taskList(isTight: tight, items: items.map {
                    RawTaskListItem(isCompleted: $0.isCompleted, children: blocks($0.children))
                })
            case .table(let alignments, let rows):
                return .table(columnAlignments: alignments, rows: rows.map {
                    RawTableRow(cells: $0.cells.map { RawTableCell(content: inlines($0.content)) })
                })
            default: return node
            }
        }

        func inlines(_ nodes: [InlineNode]) -> [InlineNode] {
            nodes.flatMap { node in
                switch node {
                case .text(let content): return matcher.split(content)
                case .emphasis(let children): return [.emphasis(children: inlines(children))]
                case .strong(let children): return [.strong(children: inlines(children))]
                case .strikethrough(let children): return [.strikethrough(children: inlines(children))]
                case .link(let destination, let children): return [.link(destination: destination, children: inlines(children))]
                case .image(let source, let children): return [.image(source: source, children: inlines(children))]
                default: return [node]
                }
            }
        }

    }

    /// Share prefixes across all placeholder names. Text is scanned once without
    /// repeatedly searching every span or copying the remaining document suffix.
    private struct PlaceholderIndex {
        private struct Node {
            var children: [Character: Int] = [:]
            var value: (span: MathSpan, rank: Int)?
        }
        private var nodes = [Node()]

        init(_ spans: [String: MathSpan]) {
            for (rank, entry) in spans.enumerated() {
                var node = 0
                for char in entry.key {
                    if let child = nodes[node].children[char] { node = child }
                    else {
                        let child = nodes.count
                        nodes[node].children[char] = child
                        nodes.append(Node())
                        node = child
                    }
                }
                nodes[node].value = (entry.value, rank)
            }
        }

        func split(_ text: String) -> [InlineNode] {
            let chars = Array(text)
            var result: [InlineNode] = [], cursor = 0, literal = 0
            while cursor < chars.count {
                var node = 0, end = cursor
                var match: (end: Int, body: String, rank: Int)?
                while end < chars.count, let child = nodes[node].children[chars[end]] {
                    node = child
                    end += 1
                    if let value = nodes[node].value, value.rank < (match?.rank ?? Int.max) {
                        match = (end, value.span.latex, value.rank)
                    }
                }
                guard let match else { cursor += 1; continue }
                if literal < cursor { result.append(.text(String(chars[literal..<cursor]))) }
                result.append(.inlineMath(match.body))
                cursor = match.end
                literal = cursor
            }
            if literal < chars.count { result.append(.text(String(chars[literal...]))) }
            return result
        }
    }
}
