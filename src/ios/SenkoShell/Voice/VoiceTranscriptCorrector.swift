import Combine
import Foundation

/// Manual AI correction of the transcript, from the voice settings sheet.
@MainActor
final class VoiceTranscriptCorrector: ObservableObject {
    struct Result: Sendable {
        let original: String
        let corrected: String
        let hasChange: Bool
        let summary: String
        let rejectedReason: String?
    }

    enum Notice: Equatable { case failed, nothingToFix }

    struct Engine {
        var correct: @Sendable (_ transcript: String, _ locale: String, _ context: ConversationContext) async -> Result
        var recordAccepted: @Sendable (Result) -> Void
        var notify: @MainActor (Notice) -> Void

        static let live = Engine(
            correct: { transcript, locale, context in
                let suggestion = await VoiceCorrectionEngine.shared.correct(transcript: transcript, locale: locale, context: context, trigger: "manual")
                return Result(original: suggestion.original, corrected: suggestion.corrected, hasChange: suggestion.hasChange,
                              summary: suggestion.diffSummary, rejectedReason: suggestion.rejectedReason)
            },
            recordAccepted: { result in
                Task.detached(priority: .utility) {
                    await VoiceCorrectionRecorder.shared.recordSuggestionAccepted(original: result.original, corrected: result.corrected, summary: result.summary)
                }
            },
            notify: { notice in
                switch notice {
                case .failed: SenkoToast.show(AppLocalized("Couldn't correct the transcript. Your text is unchanged."), duration: 2.2, systemImage: "exclamationmark.triangle.fill")
                case .nothingToFix: SenkoToast.show(AppLocalized("No corrections needed"), duration: 2.2, systemImage: "checkmark.circle")
                }
            }
        )
    }

    @Published private(set) var isRunning = false

    private let engine: Engine
    private var task: Task<Void, Never>?

    init(engine: Engine = .live) { self.engine = engine }

    func run(on input: VoiceInputViewModel, context: ConversationContext, apply: @escaping @MainActor (String) -> Void) {
        let transcript = Self.trimmed(input.transcript)
        guard !transcript.isEmpty, !input.isEditingTranscript, !isRunning else { return }
        isRunning = true
        let locale = PhoneticNormalizerRegistry.normalizedLocaleKey(input.language)
        let engine = engine
        task = Task { [weak self, weak input] in
            let result = await engine.correct(transcript, locale, context)
            guard !Task.isCancelled, let self else { return }
            isRunning = false
            // Words spoken or typed meanwhile win: a correction of older text must not replace them.
            guard let input, Self.trimmed(input.transcript) == transcript, !input.isEditingTranscript else { return }
            if result.hasChange {
                apply(result.corrected)
                engine.recordAccepted(result)
            } else if let reason = result.rejectedReason, reason == "llm_timeout" || reason.hasPrefix("llm_error") {
                engine.notify(.failed)
            } else {
                engine.notify(.nothingToFix)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        isRunning = false
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}
