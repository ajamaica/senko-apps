// Reconstructed from public declarations and frozen native behavior.
import UIKit

enum LaTeXUnicodeFallback {
    struct Glyph: Equatable {
        var character: Character
        var depth: Int
        var isSuperscript: Bool
    }

    static let maxSourceCharacters = 16384
    static let maxGlyphs = 8192

    static func convert(_ latex: String) -> [Glyph]? {
        var prepared = String(latex.prefix(maxSourceCharacters))
        for wrapper in ["text", "textbf", "mathrm", "operatorname", "mathbf", "bold"] {
            prepared = rewrite(prepared, command: wrapper, arity: 1) { $0[0] }
        }
        for fraction in ["frac", "dfrac", "tfrac"] {
            prepared = rewrite(prepared, command: fraction, arity: 2) { $0.joined(separator: "/") }
        }
        prepared = rewrite(prepared, command: "sqrt", arity: 1) { "√(" + $0[0] + ")" }
        let input = Array(expandCommands(prepared))
        var opening: [Int] = []
        var closes: [Int: Int] = [:]
        for (position, ch) in input.enumerated() {
            if ch == "{" { opening.append(position) }
            if ch == "}", let start = opening.popLast() { closes[start] = position }
        }

        var output: [Glyph] = []
        var contexts: [(end: Int, depth: Int, upper: Bool)] = []
        var depth = 0, upper = true, position = 0
        while position < input.count {
            if let context = contexts.last, context.end == position {
                depth = context.depth
                upper = context.upper
                contexts.removeLast()
                position += 1
                continue
            }
            let ch = input[position]
            if ch == "^" || ch == "_" {
                let next = position + 1
                if next < input.count {
                    if input[next] == "{", let end = closes[next] {
                        contexts.append((end, depth, upper))
                        depth += 1
                        upper = ch == "^"
                        position += 2
                        continue
                    }
                    if input[next] != "{" && input[next] != "}" && !input[next].isWhitespace {
                        output.append(Glyph(character: input[next], depth: depth + 1, isSuperscript: ch == "^"))
                        position += 2
                        continue
                    }
                }
            } else if ch != "{" && ch != "}" {
                output.append(Glyph(character: ch, depth: depth, isSuperscript: upper))
            }
            position += 1
        }
        var consecutiveSpaces = 0
        let compacted = output.filter { glyph in
            consecutiveSpaces = glyph.character == " " ? consecutiveSpaces + 1 : 0
            return consecutiveSpaces <= 2
        }
        let trimmed = compacted.drop(while: { $0.character.isWhitespace })
            .reversed().drop(while: { $0.character.isWhitespace }).reversed()
        let bounded = Array(trimmed.prefix(maxGlyphs))
        return bounded.isEmpty ? nil : bounded
    }

    static func rewrite(_ text: String, command: String, arity: Int, transform: ([String]) -> String) -> String {
        guard arity >= 0 else { return text }
        let pattern = NSRegularExpression.escapedPattern(for: "\\" + command)
            + String(repeating: #"\{([^{}]*)\}"#, count: arity)
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return text }
        let source = text as NSString
        let matches = expression.matches(in: text, range: NSRange(location: 0, length: source.length))
        var cursor = 0, output = ""
        for match in matches {
            output += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let arguments = (0..<arity).map { source.substring(with: match.range(at: $0 + 1)) }
            output += transform(arguments)
            cursor = NSMaxRange(match.range)
        }
        output += source.substring(from: cursor)
        return output
    }

    static func attributedString(_ glyphs: [Glyph], fontSize: CGFloat, color: UIColor) -> NSAttributedString {
        let output = NSMutableAttributedString(string: "")
        for glyph in glyphs {
            let substitution = glyph.depth == 1
                ? (glyph.isSuperscript ? superscript[glyph.character] : subscriptCharacters[glyph.character]) : nil
            let text = String(substitution ?? glyph.character)
            let level = substitution == nil ? min(glyph.depth, 2) : 0
            let size = fontSize * pow(0.72, CGFloat(level))
            // Letters that are not Unicode math symbols use the system font; everything else prefers STIX.
            let alphabetic = text.unicodeScalars.allSatisfy { $0.properties.isAlphabetic && !$0.properties.isMath }
            // style: exception (Markdown and code: formula glyph fonts)
            let font = alphabetic ? UIFont.systemFont(ofSize: size)
                // style: exception (Markdown and code: formula glyph fonts)
                : (UIFont(name: "STIXTwoMath-Regular", size: size) ?? UIFont.systemFont(ofSize: size))
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            if level > 0 {
                let offset = fontSize * 0.34 * (level == 1 ? 1.0 : 1.35)
                attributes[.baselineOffset] = glyph.isSuperscript ? offset : -offset
            }
            output.append(NSAttributedString(string: text, attributes: attributes))
        }
        return output
    }

    static func draw(_ glyphs: [Glyph], displayMode: Bool, fontSize: CGFloat, color: UIColor) -> SwiftMathRenderResult {
        let text = attributedString(glyphs, fontSize: fontSize, color: color)
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let constraint = CGSize(width: displayMode ? 600 : 2000, height: displayMode ? 2000 : 200)
        let bounds = text.boundingRect(with: constraint, options: options, context: nil)
        let size = CGSize(width: ceil(bounds.width) + 4, height: min(ceil(bounds.height) + 8, constraint.height + 2))
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            text.draw(with: CGRect(x: 2, y: 4, width: ceil(bounds.width), height: size.height - 4), options: options, context: nil)
        }
        return SwiftMathRenderResult(image: image, size: size, baselineFromBottom: 0)
    }

    private static func expandCommands(_ text: String) -> String {
        let input = Array(text)
        var output = "", position = 0
        while position < input.count {
            guard input[position] == "\\" else {
                output.append(input[position]); position += 1; continue
            }
            position += 1
            let start = position
            while position < input.count && asciiLetter(input[position]) { position += 1 }
            if start != position {
                output += commandCharacters[String(input[start..<position])] ?? ""
            } else if position < input.count {
                switch input[position] {
                case ",", ";": output += " "
                case "!": break
                default: output.append(input[position])
                }
                position += 1
            }
        }
        return output
    }

    private static func asciiLetter(_ ch: Character) -> Bool {
        ch.unicodeScalars.count == 1 && (("a"..."z").contains(ch) || ("A"..."Z").contains(ch))
    }

    private static let superscript: [Character: Character] = Dictionary(uniqueKeysWithValues:
        zip("0123456789+-−=()in", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁻⁼⁽⁾ⁱⁿ"))
    private static let subscriptCharacters: [Character: Character] = Dictionary(uniqueKeysWithValues:
        zip("0123456789+-−=()aehijklmnoprstuvx", "₀₁₂₃₄₅₆₇₈₉₊₋₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓ"))
    private static let commandCharacters: [String: String] = [
        "Delta": "Δ",
        "Gamma": "Γ",
        "Lambda": "Λ",
        "Leftarrow": "⇐",
        "Leftrightarrow": "⇔",
        "Omega": "Ω",
        "Phi": "Φ",
        "Pi": "Π",
        "Psi": "Ψ",
        "Rightarrow": "⇒",
        "Sigma": "Σ",
        "Theta": "Θ",
        "Xi": "Ξ",
        "alpha": "α",
        "angle": "∠",
        "approx": "≈",
        "beta": "β",
        "cap": "∩",
        "cdot": "·",
        "cdots": "⋯",
        "chi": "χ",
        "circ": "°",
        "cup": "∪",
        "deg": "°",
        "degree": "°",
        "delta": "δ",
        "div": "÷",
        "epsilon": "ε",
        "equiv": "≡",
        "eta": "η",
        "exists": "∃",
        "forall": "∀",
        "gamma": "γ",
        "geq": "≥",
        "iff": "⇔",
        "implies": "⇒",
        "in": "∈",
        "infty": "∞",
        "int": "∫",
        "iota": "ι",
        "kappa": "κ",
        "lambda": "λ",
        "ldots": "…",
        "leftarrow": "←",
        "leq": "≤",
        "mp": "∓",
        "mu": "μ",
        "nabla": "∇",
        "neq": "≠",
        "notin": "∉",
        "nu": "ν",
        "omega": "ω",
        "omicron": "ο",
        "partial": "∂",
        "perp": "⊥",
        "phi": "φ",
        "pi": "π",
        "pm": "±",
        "prime": "′",
        "prod": "∏",
        "propto": "∝",
        "psi": "ψ",
        "qquad": "    ",
        "quad": "  ",
        "rho": "ρ",
        "rightarrow": "→",
        "sigma": "σ",
        "subset": "⊂",
        "sum": "∑",
        "supset": "⊃",
        "tau": "τ",
        "theta": "θ",
        "times": "×",
        "to": "→",
        "upsilon": "υ",
        "varepsilon": "ε",
        "varphi": "φ",
        "varpi": "ϖ",
        "varrho": "ϱ",
        "varsigma": "ς",
        "vartheta": "ϑ",
        "vdots": "⋮",
        "xi": "ξ",
        "zeta": "ζ"
    ]
}
