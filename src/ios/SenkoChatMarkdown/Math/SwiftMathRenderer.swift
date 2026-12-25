import SwiftMath
import UIKit

/// A rendered formula bitmap. A reference type so the shared cache can hand out the same
/// instance for the same key.
final class SwiftMathRenderResult {
    let image: UIImage
    /// The bitmap size in points (equal to `image.size`).
    let size: CGSize
    /// Distance from the bitmap's bottom edge to the formula's baseline. 0 means unknown.
    let baselineFromBottom: CGFloat

    init(image: UIImage, size: CGSize, baselineFromBottom: CGFloat) {
        self.image = image
        self.size = size
        self.baselineFromBottom = baselineFromBottom
    }
}

/// Renders LaTeX to bitmaps for `MathAttachment`: SwiftMath first, then a Unicode
/// approximation for what SwiftMath cannot draw (CJK, unknown commands).
///
/// Bitmaps bake in a concrete text colour, so the interface style is part of every cache key:
/// a theme switch never serves glyphs in the other theme's colour.
enum SwiftMathRenderer {
    private static let cache: NSCache<NSString, SwiftMathRenderResult> = {
        let cache = NSCache<NSString, SwiftMathRenderResult>()
        cache.countLimit = 256
        return cache
    }()

    // MARK: Style

    /// The style formulas are drawn for. On the main thread this follows the key window's
    /// override (the in-app theme picker) and then the window's own trait; elsewhere, or with
    /// no window, the current trait collection.
    static var interfaceStyle: UIUserInterfaceStyle {
        if Thread.isMainThread, let style = MainActor.assumeIsolated({ keyWindowStyle() }) {
            return style
        }
        return UITraitCollection.current.userInterfaceStyle
    }

    @MainActor
    private static func keyWindowStyle() -> UIUserInterfaceStyle? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first
        guard let window else { return nil }
        if window.overrideUserInterfaceStyle != .unspecified { return window.overrideUserInterfaceStyle }
        return window.traitCollection.userInterfaceStyle
    }

    /// The label colour resolved for `style`. Rasterising has no trait ancestor, so a dynamic
    /// colour would draw black, invisible on the dark theme.
    static func textColor(for style: UIUserInterfaceStyle) -> UIColor {
        // style: exception (Markdown and code: formula ink)
        UIColor.label.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
    }

    /// Font sizes outside this range (and NaN or infinity) are declined: `Int(_:)` traps on a
    /// non-finite value, and a huge size would ask for a huge bitmap.
    static let fontSizeRange: ClosedRange<CGFloat> = 1...512

    /// Sources longer than this (UTF-8 bytes) skip SwiftMath, whose typesetting runs on main.
    /// The fallback still draws them, clipped to its fixed bounds.
    static let maxSwiftMathSourceBytes = 8_192

    /// The largest bitmap SwiftMath may produce, per side in points. Larger formulas go to the
    /// fallback, whose bounds are fixed.
    static let maxBitmapSide: CGFloat = 4_096

    static func isUsable(fontSize: CGFloat) -> Bool {
        fontSize.isFinite && fontSizeRange.contains(fontSize)
    }

    static func cacheKey(prefix: String = "", style: UIUserInterfaceStyle, displayMode: Bool,
                         fontSize: CGFloat, latex: String) -> NSString {
        let styleTag = style == .dark ? "dark" : "light"
        // Callers check `isUsable(fontSize:)` first; the clamp keeps the conversion total anyway.
        let size = fontSize.isFinite ? Int(min(max(fontSize, 0), 10_000)) : 0
        return "\(prefix)\(styleTag)|\(displayMode ? "display" : "inline")|\(size)|\(latex)" as NSString
    }

    static func cached(_ key: NSString) -> SwiftMathRenderResult? { cache.object(forKey: key) }
    static func store(_ result: SwiftMathRenderResult, for key: NSString) { cache.setObject(result, forKey: key) }

    // MARK: SwiftMath

    /// Renders with SwiftMath. Returns nil when the source has a scalar above U+2FFF (CJK,
    /// kana, Hangul, emoji: SwiftMath would draw blanks), on a parse error, or when the result
    /// has no size. Callers then try `renderFallback`. Main thread only, except for cache hits.
    static func render(latex: String, displayMode: Bool, fontSize: CGFloat = 17) -> SwiftMathRenderResult? {
        guard isUsable(fontSize: fontSize), latex.utf8.count <= maxSwiftMathSourceBytes else { return nil }
        let style = interfaceStyle
        let key = cacheKey(style: style, displayMode: displayMode, fontSize: fontSize, latex: latex)
        if let hit = cached(key) { return hit }

        let source = LaTeXNormalizer.normalize(latex.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !source.unicodeScalars.contains(where: { $0.value > 0x2FFF }) else { return nil }

        // SwiftMath typesets through a UIView. Off the main thread only cache hits are served;
        // the caller falls back as for any other miss (production renders on main).
        guard Thread.isMainThread else { return nil }
        let color = textColor(for: style)
        let result = MainActor.assumeIsolated {
            typeset(source, displayMode: displayMode, fontSize: fontSize, color: color)
        }
        if let result { store(result, for: key) }
        return result
    }

    @MainActor
    private static func typeset(_ source: String, displayMode: Bool, fontSize: CGFloat,
                                color: UIColor) -> SwiftMathRenderResult? {
        let label = MTMathUILabel()
        label.labelMode = displayMode ? .display : .text
        label.textAlignment = displayMode ? .center : .left
        label.fontSize = fontSize
        label.textColor = color
        label.latex = source
        guard label.error == nil else { return nil }

        let intrinsic = label.intrinsicContentSize
        guard intrinsic.width > 0, intrinsic.height > 0 else { return nil }
        guard intrinsic.width.isFinite, intrinsic.height.isFinite else { return nil }
        let size = CGSize(width: ceil(intrinsic.width + 4), height: ceil(max(intrinsic.height, fontSize / 2)))
        guard size.width <= SwiftMathRenderer.maxBitmapSide, size.height <= SwiftMathRenderer.maxBitmapSide else { return nil }

        // Lay out at the bitmap frame first: layout is what positions the display list.
        label.frame = CGRect(origin: .zero, size: size)
        label.setNeedsLayout()
        label.layoutIfNeeded()
        guard let display = label.displayList else { return nil }

        let image = UIGraphicsImageRenderer(size: size).image { context in
            let cg = context.cgContext
            // SwiftMath draws in a y-up space (its label flips its layer); flip to match.
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
            display.draw(cg)
        }

        let inkHeight = max(display.ascent + display.descent, fontSize / 2)
        let baseline = (size.height - inkHeight) / 2 + display.descent + label.contentInsets.bottom
        guard baseline.isFinite else { return SwiftMathRenderResult(image: image, size: size, baselineFromBottom: 0) }
        return SwiftMathRenderResult(image: image, size: size, baselineFromBottom: baseline)
    }

    // MARK: Fallback

    /// Draws a Unicode approximation of `latex` (Greek letters, operators, real or simulated
    /// super- and subscripts). Shares the cache under an `F:` prefix. The baseline is always
    /// reported as unknown (0). Returns nil when nothing is left to draw.
    static func renderFallback(latex: String, displayMode: Bool, fontSize: CGFloat = 17) -> SwiftMathRenderResult? {
        guard isUsable(fontSize: fontSize) else { return nil }
        let style = interfaceStyle
        let key = cacheKey(prefix: "F:", style: style, displayMode: displayMode, fontSize: fontSize, latex: latex)
        if let hit = cached(key) { return hit }
        guard let pieces = LaTeXUnicodeFallback.convert(latex) else { return nil }
        let result = LaTeXUnicodeFallback.draw(pieces, displayMode: displayMode, fontSize: fontSize,
                                               color: textColor(for: style))
        store(result, for: key)
        return result
    }
}

/// Source rewrites applied before SwiftMath parses a formula, for commands it lacks.
enum LaTeXNormalizer {
    private static let replacements: [(String, String)] = [
        ("\\dots", "\\ldots"),
        ("\\implies", "\\Rightarrow"),
        ("\\iff", "\\Leftrightarrow"),
        ("\\dfrac", "\\frac"),
        ("\\tfrac", "\\frac"),
        ("\\displaystyle", ""),
    ]

    private static let environments: [(String, String)] = [
        ("align*", "aligned"),
        ("align", "aligned"),
        ("gather*", "gather"),
        ("gathered", "gather"),
    ]

    /// Environments SwiftMath draws only with exactly two columns; any other count is a
    /// parse error for the whole formula.
    private static let twoColumnEnvironments: Set<String> = ["aligned", "split", "eqalign"]

    static func normalize(_ latex: String) -> String {
        guard latex.contains("\\") else { return latex }
        var out = ""
        out.reserveCapacity(latex.utf8.count)
        let chars = Array(latex)
        var i = 0
        while i < chars.count {
            guard chars[i] == "\\" else {
                out.append(chars[i])
                i += 1
                continue
            }
            // A command: backslash plus letters. Compare whole names so `\iff` never eats `\iffy`.
            var end = i + 1
            while end < chars.count, chars[end].isLetter, chars[end].isASCII { end += 1 }
            let name = String(chars[i..<end])
            if name == "\\begin" || name == "\\end", let renamed = environment(in: chars, at: end) {
                out += name + "{" + renamed.name + "}"
                i = renamed.end
                continue
            }
            if name == "\\bold", end < chars.count, chars[end] == "{" {
                out += "\\mathbf"
                i = end
                continue
            }
            if let replacement = replacements.first(where: { $0.0 == name })?.1 {
                out += replacement
            } else {
                out += name
                if end == i + 1, end < chars.count {
                    // A backslash before a non-letter (`\,`, `\\`): keep the pair as is.
                    out.append(chars[end])
                    end += 1
                }
            }
            i = end
        }
        guard out.contains("\\begin{") else { return out }
        return String(fitTwoColumnEnvironments(Array(out)))
    }

    /// `{align*}` after `\begin` or `\end`, renamed; nil for other environments.
    private static func environment(in chars: [Character], at start: Int) -> (name: String, end: Int)? {
        // Environment names are short; a bounded look-ahead keeps many unclosed `\begin{`
        // from making this quadratic.
        let window = chars[start..<min(chars.count, start + 12)]
        guard start < chars.count, chars[start] == "{",
              let close = window.firstIndex(of: "}") else { return nil }
        let name = String(chars[(start + 1)..<close])
        guard let renamed = environments.first(where: { $0.0 == name })?.1 else { return nil }
        return (renamed, close + 1)
    }

    // MARK: Column counts

    /// Rewrites each complete two-column environment whose rows have one column or more
    /// than two, innermost first. Environments with two columns, or with no `\end`
    /// (a formula still streaming in), come back unchanged.
    private static func fitTwoColumnEnvironments(_ chars: [Character]) -> [Character] {
        var out: [Character] = []
        out.reserveCapacity(chars.count)
        var i = 0
        while i < chars.count {
            if let open = environmentTag(in: chars, at: i), open.isBegin,
               twoColumnEnvironments.contains(open.name),
               let close = matchingEnd(in: chars, from: open.end) {
                let body = fitTwoColumnEnvironments(Array(chars[open.end..<close.start]))
                out += chars[i..<open.end]
                out += twoColumns(body)
                out += chars[close.start..<close.end]
                i = close.end
                continue
            }
            let next = step(in: chars, at: i)
            out += chars[i..<next]
            i = next
        }
        return out
    }

    /// The index after the token at `i`: a backslash and the character it escapes, or one
    /// character. Keeps `\\` and `\&` whole.
    private static func step(in chars: [Character], at i: Int) -> Int {
        chars[i] == "\\" && i + 1 < chars.count ? i + 2 : i + 1
    }

    /// `\begin{name}` or `\end{name}` starting at `i`.
    private static func environmentTag(in chars: [Character], at i: Int)
        -> (isBegin: Bool, name: String, end: Int)? {
        guard chars[i] == "\\" else { return nil }
        let isBegin: Bool
        let brace: Int
        if chars[i...].starts(with: "\\begin{") {
            (isBegin, brace) = (true, i + 6)
        } else if chars[i...].starts(with: "\\end{") {
            (isBegin, brace) = (false, i + 4)
        } else {
            return nil
        }
        // The same bounded look-ahead as `environment(in:at:)`.
        guard let close = chars[brace..<min(chars.count, brace + 12)].firstIndex(of: "}") else { return nil }
        return (isBegin, String(chars[(brace + 1)..<close]), close + 1)
    }

    /// The `\end{…}` that closes an environment whose body starts at `start`.
    private static func matchingEnd(in chars: [Character], from start: Int) -> (start: Int, end: Int)? {
        var depth = 1
        var i = start
        while i < chars.count {
            if let tag = environmentTag(in: chars, at: i) {
                depth += tag.isBegin ? 1 : -1
                if depth == 0 { return (i, tag.end) }
                i = tag.end
            } else {
                i = step(in: chars, at: i)
            }
        }
        return nil
    }

    /// An environment body with exactly two columns. One column gets an empty second one,
    /// which keeps LaTeX's right alignment. Columns after the second (`a &= b && \text{why}`)
    /// join the second after a `\qquad`.
    private static func twoColumns(_ body: [Character]) -> [Character] {
        var rows = cells(of: body)
        let columns = rows.map(\.count).max() ?? 0
        guard columns != 2, columns > 0 else { return body }
        if columns == 1 {
            rows[0].append([])
        } else {
            let gap = Array("\\qquad ")
            for index in rows.indices where rows[index].count > 2 {
                // Columns pair up as in `align`: the gap goes before each new pair only.
                var second = rows[index][1]
                var startsPair = false
                for (offset, extra) in rows[index][2...].enumerated() {
                    if offset.isMultiple(of: 2) { startsPair = true }
                    guard !extra.allSatisfy(\.isWhitespace) else { continue }
                    second += (startsPair ? gap : []) + extra
                    startsPair = false
                }
                rows[index] = [rows[index][0], second]
            }
        }
        return Array(rows.map { $0.joined(separator: "&") }.joined(separator: "\\\\"))
    }

    /// Splits a body into rows at `\\` and cells at `&`, outside braces and nested environments.
    private static func cells(of body: [Character]) -> [[[Character]]] {
        var rows: [[[Character]]] = [[[]]]
        var braces = 0, nested = 0
        var i = 0
        func append(_ piece: ArraySlice<Character>) {
            rows[rows.count - 1][rows[rows.count - 1].count - 1] += piece
        }
        while i < body.count {
            let outside = braces == 0 && nested == 0
            if let tag = environmentTag(in: body, at: i) {
                nested = max(0, nested + (tag.isBegin ? 1 : -1))
                append(body[i..<tag.end])
                i = tag.end
            } else if body[i] == "\\" {
                let next = step(in: body, at: i)
                if outside, next == i + 2, body[i + 1] == "\\" {
                    rows.append([[]])
                } else {
                    append(body[i..<next])
                }
                i = next
            } else {
                switch body[i] {
                case "&" where outside: rows[rows.count - 1].append([])
                case "{": braces += 1; append(body[i...i])
                case "}": braces = max(0, braces - 1); append(body[i...i])
                default: append(body[i...i])
                }
                i += 1
            }
        }
        return rows
    }
}
