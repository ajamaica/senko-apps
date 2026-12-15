import Combine
import Foundation

protocol CorrectionSignalSource: Sendable {
    var sourceIdentifier: String { get }
    var defaultWeight: Double { get }
    func lookupCandidates(forPhoneticKeys keys: [String], locale: String, limit: Int) async -> [CorrectionCandidate]
}

struct CorrectionCandidate: Sendable {
    let phoneticKey: String
    let term: String
    let confidence: Double
    let sourceIdentifier: String
    let evidence: String
}

struct ConfusionDictionarySource: CorrectionSignalSource {
    let sourceIdentifier = "confusion_dictionary"
    let defaultWeight: Double = 1.0

    func lookupCandidates(forPhoneticKeys keys: [String], locale: String, limit: Int) async -> [CorrectionCandidate] {
        guard limit > 0, let storage = VoiceCorrectionDB.shared else { return [] }
        let matches = await storage.lookupConfusion(phoneticKeys: keys, locale: locale,
                                                   minConfidence: VoiceCorrectionConfig.minConfusionConfidence, limit: limit)
        return matches.map { entry in
            let heard = entry.variants.first ?? entry.phoneticKey
            let note = "\(heard)→\(entry.correctedTerm)（用户亲自修正过 \(entry.frequency) 次）"
            return CorrectionCandidate(phoneticKey: entry.phoneticKey,
                                       term: entry.correctedTerm,
                                       confidence: entry.confidence,
                                       sourceIdentifier: sourceIdentifier,
                                       evidence: note)
        }
    }
}

struct TypedVocabularySource: CorrectionSignalSource {
    let sourceIdentifier = "typed_vocabulary"
    let defaultWeight = 0.6

    func lookupCandidates(forPhoneticKeys keys: [String], locale: String, limit: Int) async -> [CorrectionCandidate] {
        guard limit > 0, let storage = VoiceCorrectionDB.shared else { return [] }
        let matches = await storage.lookupVocabulary(phoneticKeys: keys, locale: locale, limit: limit)
        return matches.map { entry in
            let strength = min(1.0, Double(entry.frequency) / 10.0)
            let note = "\(entry.term)（用户输入记录中出现 \(entry.frequency) 次）"
            return CorrectionCandidate(phoneticKey: entry.phoneticKey,
                                       term: entry.term,
                                       confidence: strength,
                                       sourceIdentifier: sourceIdentifier,
                                       evidence: note)
        }
    }
}

// Tunables are compatibility values captured from the original public interface.
enum VoiceCorrectionConfig {
    static let minConfusionConfidence: Double = 0.3
    static let maxCandidates: Int = 20
    static let retrievalBudgetMs: Int = 80
    static let correctionBudgetMs: Int = 5000
    static let maxCharChangeRatio: Double = 0.5
}

@MainActor
final class VoiceCorrectionCollectionConsent: ObservableObject {
    static let shared = VoiceCorrectionCollectionConsent()

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: "voiceCorrectionCollectionEnabled") }
    }
    @Published var hasPrompted: Bool {
        didSet { UserDefaults.standard.set(hasPrompted, forKey: "voiceCorrectionCollectionPrompted") }
    }

    private init() {
        let preferences = UserDefaults.standard
        isEnabled = preferences.bool(forKey: "voiceCorrectionCollectionEnabled")
        hasPrompted = preferences.bool(forKey: "voiceCorrectionCollectionPrompted")
    }

    nonisolated static var collectionEnabled: Bool {
        UserDefaults.standard.bool(forKey: "voiceCorrectionCollectionEnabled")
    }
}
