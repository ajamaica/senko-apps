import Foundation
import NaturalLanguage

/// `apple-nlp`: language detection, tokens, tagging, entities, sentiment and
/// word embeddings with the NaturalLanguage framework.
enum NLPTool {
    static let name = "apple-nlp"

    static let help = """
        apple-nlp - Natural language processing using Apple NaturalLanguage framework

        USAGE:
          apple-nlp <command> [options]

        COMMANDS:
          language    Detect language of text
          tokenize   Tokenize text into words, sentences, or paragraphs
          pos        Part-of-speech tagging
          ner        Named entity recognition
          sentiment  Sentiment analysis
          embed      Get text embeddings
          analyze    Run all analyses at once

        COMMON OPTIONS:
          --help, -h           Print this help and exit with status 0; runs nothing else
          --compact            Print the JSON on one line, not indented with sorted keys
          -q, --quiet          Print only "data" ({} if none); on failure only "error"
          --text <string>      Input text (or pipe via stdin)

        TOKENIZE OPTIONS:
          --unit <type>        Token unit: word, sentence, paragraph (default: word)

        SENTIMENT OPTIONS:
          --per-sentence       Analyze each sentence separately

        EMBED OPTIONS:
          --model <name>       Embedding model (default: auto-detect from language)

        EXAMPLES:
          apple-nlp language --text "Bonjour le monde"
          echo "Hello world" | apple-nlp tokenize
          apple-nlp pos --text "The quick brown fox jumps"
          apple-nlp ner --text "Tim Cook announced at Apple Park in Cupertino"
          apple-nlp sentiment --text "I love this product" --per-sentence
          apple-nlp embed --text "hello"
          apple-nlp analyze --text "Apple Inc. reported great earnings today."

        """

    private typealias Command = (NativeToolCall, String) -> Int32

    private static let commands: [String: Command] = [
        "language": language, "tokenize": tokenize, "pos": pos, "ner": ner,
        "sentiment": sentiment, "embed": embed, "analyze": analyze,
    ]

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        guard let command = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }
        guard let handler = commands[command] else {
            _ = call.help(help)
            return call.usage(command, "Unknown command '\(command)'. Valid commands: language, sentiment, ner, pos, tokenize, analyze, embed. Use --help for details.")
        }
        // Every command takes its text from --text or stdin.
        if let text = call.value("--text"), !text.isEmpty { return handler(call, text) }
        if let text = call.readStdin(), !text.isEmpty { return handler(call, text) }
        _ = call.help(help)
        return call.usage(command, "No input text. Use --text or pipe via stdin.")
    }

    // MARK: - Helpers

    private static func sentimentLabel(_ score: Double) -> String {
        score < -0.1 ? "negative" : score > 0.1 ? "positive" : "neutral"
    }

    /// Sentiment of the paragraph at the start of `text`, 0 when untagged.
    private static func sentimentScore(_ text: String) -> Double {
        let tagger = NLTagger(tagSchemes: [.sentimentScore])
        tagger.string = text
        let (tag, _) = tagger.tag(at: text.startIndex, unit: .paragraph, scheme: .sentimentScore)
        return tag.map { ($0.rawValue as NSString).doubleValue } ?? 0
    }

    private static func tokens(_ text: String, unit: NLTokenUnit) -> [Range<String.Index>] {
        let tokenizer = NLTokenizer(unit: unit)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex)
    }

    private static let entityTypes: [NLTag: String] = [
        .personalName: "PersonalName", .placeName: "PlaceName", .organizationName: "OrganizationName",
    ]

    /// People, places and organizations, with their type name.
    private static func entities(_ text: String) -> [(range: Range<String.Index>, type: String)] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var found: [(Range<String.Index>, String)] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if let tag, let type = entityTypes[tag] { found.append((range, type)) }
            return true
        }
        return found
    }

    /// Lexical class of each word (`Other` when untagged).
    private static func lexicalClasses(_ text: String, schemes: [NLTagScheme]) -> [(range: Range<String.Index>, tag: String)] {
        let tagger = NLTagger(tagSchemes: schemes)
        tagger.string = text
        var found: [(Range<String.Index>, String)] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            found.append((range, tag?.rawValue ?? "Other"))
            return true
        }
        return found
    }

    // MARK: - Commands

    private static func language(_ call: NativeToolCall, _ text: String) -> Int32 {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let dominant = recognizer.dominantLanguage
        let hypotheses = recognizer.languageHypotheses(withMaximum: 5)
        let list = hypotheses.sorted { $0.value > $1.value }
            .map { ["language": $0.key.rawValue, "confidence": $0.value] as [String: Any] }
        let confidence: Any = dominant.flatMap { hypotheses[$0] } ?? 0
        return call.ok("language", [
            "dominant": ["language": dominant?.rawValue ?? "unknown", "confidence": confidence],
            "hypotheses": list,
        ])
    }

    private static func tokenize(_ call: NativeToolCall, _ text: String) -> Int32 {
        let (unitName, unit): (String, NLTokenUnit) = switch call.value("--unit") {
        case "sentence": ("sentence", .sentence)
        case "paragraph": ("paragraph", .paragraph)
        default: ("word", .word)
        }
        let list = tokens(text, unit: unit).map { String(text[$0]) }
        return call.ok("tokenize", ["unit": unitName, "tokens": list, "count": list.count])
    }

    private static func pos(_ call: NativeToolCall, _ text: String) -> Int32 {
        let list = lexicalClasses(text, schemes: [.tokenType, .lexicalClass])
            .map { ["token": String(text[$0.range]), "tag": $0.tag] }
        return call.ok("pos", ["tokens": list, "count": list.count])
    }

    private static func ner(_ call: NativeToolCall, _ text: String) -> Int32 {
        let list = entities(text).map { entity -> [String: Any] in
            let range = NSRange(entity.range, in: text)
            return [
                "text": String(text[entity.range]),
                "type": entity.type,
                "range": ["location": range.location, "length": range.length],
            ]
        }
        return call.ok("ner", ["entities": list, "count": list.count])
    }

    private static func sentiment(_ call: NativeToolCall, _ text: String) -> Int32 {
        let score = sentimentScore(text)
        var data: [String: Any] = ["score": score, "label": sentimentLabel(score)]
        if call.has("--per-sentence") {
            data["per_sentence"] = tokens(text, unit: .sentence).map { range -> [String: Any] in
                let sentence = String(text[range])
                let score = sentimentScore(sentence)
                return ["text": sentence, "score": score, "label": sentimentLabel(score)]
            }
        }
        return call.ok("sentiment", data)
    }

    private static func embed(_ call: NativeToolCall, _ text: String) -> Int32 {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let language = recognizer.dominantLanguage ?? .english
        guard let embedding = NLEmbedding.wordEmbedding(for: language) else {
            return call.fail("embed", .notAvailable, "No word embedding available for language: \(language.rawValue)",
                             exit: NativeTool.Exit.notAvailable)
        }
        let words = tokens(text, unit: .word).map { range -> [String: Any] in
            let word = String(text[range])
            return ["word": word, "vector": embedding.vector(for: word) ?? NSNull(), "dimension": embedding.dimension]
        }
        return call.ok("embed", ["words": words, "model": "NLEmbedding.word/\(language.rawValue)"])
    }

    private static func analyze(_ call: NativeToolCall, _ text: String) -> Int32 {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        var posCounts: [String: Int] = [:]
        for word in lexicalClasses(text, schemes: [.lexicalClass]) { posCounts[word.tag, default: 0] += 1 }
        let score = sentimentScore(text)
        return call.ok("analyze", [
            "language": recognizer.dominantLanguage?.rawValue ?? "unknown",
            "token_count": tokens(text, unit: .word).count,
            "entities": entities(text).map { ["text": String(text[$0.range]), "type": $0.type] },
            "sentiment": ["score": score, "label": sentimentLabel(score)],
            "pos_tags": posCounts,
        ])
    }
}
