import Foundation

/// Character classes and word sets shared by the voice-correction pieces.
/// The Chinese sets are generated (see `VoiceLexicon+Generated.swift`); the
/// English function-word set is written by hand below.
enum VoiceLexicon {
    /// CJK Unified Ideographs, U+4E00–U+9FFF.
    static func isCJK(_ c: Character) -> Bool {
        c.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    static func isASCIILetter(_ c: Character) -> Bool {
        guard let v = c.asciiValue else { return false }
        return (v >= 65 && v <= 90) || (v >= 97 && v <= 122)
    }

    static func isASCIIDigit(_ c: Character) -> Bool {
        guard let v = c.asciiValue else { return false }
        return v >= 48 && v <= 57
    }

    static func isASCIIUppercase(_ c: Character) -> Bool {
        guard let v = c.asciiValue else { return false }
        return v >= 65 && v <= 90
    }

    static func isASCIIAlphanumeric(_ c: Character) -> Bool { isASCIILetter(c) || isASCIIDigit(c) }

    /// Chinese numeral characters, including the colloquial 两.
    static let chineseNumerals: Set<Character> = Set("零一二三四五六七八九十百千万两")

    /// English words too common to be worth learning as vocabulary: articles,
    /// pronouns, auxiliaries, prepositions, conjunctions and filler words.
    /// Compared lowercased.
    static let englishFunctionWords: Set<String> = [
        // articles and determiners
        "a", "an", "the", "this", "that", "these", "those", "each", "every", "some", "any",
        "no", "all", "both", "either", "neither", "such", "other", "another", "much", "many",
        "more", "most", "few", "less", "own",
        // pronouns
        "i", "me", "my", "mine", "myself", "we", "us", "our", "ours", "ourselves",
        "you", "your", "yours", "yourself", "yourselves", "he", "him", "his", "himself",
        "she", "her", "hers", "herself", "it", "its", "itself", "they", "them", "their",
        "theirs", "themselves", "who", "whom", "whose", "which", "what", "whatever",
        "someone", "something", "anyone", "anything", "everyone", "everything", "nothing",
        // auxiliaries and modals
        "be", "am", "is", "are", "was", "were", "been", "being", "have", "has", "had",
        "having", "do", "does", "did", "doing", "done", "will", "would", "shall", "should",
        "can", "could", "may", "might", "must", "ought",
        "im", "ive", "id", "ill", "youre", "dont", "doesnt", "didnt", "isnt", "arent",
        "wasnt", "werent", "cant", "couldnt", "wont", "wouldnt", "shouldnt", "lets", "thats",
        // prepositions
        "about", "above", "across", "after", "against", "along", "among", "around", "at",
        "before", "behind", "below", "beneath", "beside", "between", "beyond", "by", "down",
        "during", "except", "for", "from", "in", "inside", "into", "like", "near", "of",
        "off", "on", "onto", "out", "outside", "over", "past", "since", "through",
        "throughout", "till", "to", "toward", "towards", "under", "until", "up", "upon",
        "via", "with", "within", "without",
        // conjunctions and connectives
        "and", "but", "or", "nor", "so", "yet", "if", "then", "else", "than", "because",
        "although", "though", "while", "whereas", "unless", "whether", "as", "once",
        "when", "where", "why", "how", "also", "however", "therefore", "thus",
        // adverbs and fillers
        "not", "very", "too", "just", "only", "even", "still", "already", "again", "ever",
        "never", "always", "often", "here", "there", "now", "well", "really", "quite",
        "maybe", "perhaps", "yes", "yeah", "ok", "okay", "oh", "um", "uh", "hmm", "please",
        "thanks", "thank",
    ]
}
