import Foundation

protocol CorrectionStrategy: Sendable {
    var strategyIdentifier: String { get }
    func correct(transcript: String, candidates: [CorrectionCandidate], context: ConversationContext, locale: String) async throws -> CorrectionOutcome
}
final class PromptDiagnosticsSink: @unchecked Sendable {
    var vocabTerms: [String] = []
    var confusionLines: [String] = []
    var blockChars: [String: Int] = [:]
    init() {}
}
struct CorrectionOutcome: Sendable {
    let correctedText: String
    let modelGroupUsed: String
    let durationMs: Int
    var prompt: String? = nil
    var diagnostics: PromptDiagnosticsSink? = nil
}
enum CorrectionError: Error { case noModelAvailable, emptyResponse, timedOut }

struct LLMCorrectionStrategy: CorrectionStrategy {
    let strategyIdentifier = "llm"
    func correct(transcript: String, candidates: [CorrectionCandidate], context: ConversationContext, locale: String) async throws -> CorrectionOutcome {
        let start = Date()
        guard let resolved = await CorrectionModelResolver.resolve() else { throw CorrectionError.noModelAvailable }
        let diagnostics = PromptDiagnosticsSink()
        let prompt = Self.buildPrompt(transcript: transcript, candidates: candidates, context: context, diagnostics: diagnostics)
        let provider = await AIChatViewModel.makeAgentProvider(for: resolved.entry)
        let stream = try await provider.streamAgentMessage(messages: [AgentMessage(role: .user, parts: [.text(prompt)])],
            systemPrompt: Self.systemPrompt, tools: [],
            maxTokens: Self.correctionMaxTokens(transcriptChars: transcript.count, modelCap: resolved.entry.model.maxOutputTokens), thinkingLevel: .off)
        var response = ""
        for try await event in stream {
            try Task.checkCancellation()
            if case .textDelta(let text) = event { response += text }
        }
        try Task.checkCancellation()
        let cleaned = Self.cleanResponse(response)
        guard !cleaned.isEmpty else { throw CorrectionError.emptyResponse }
        return CorrectionOutcome(correctedText: cleaned, modelGroupUsed: resolved.groupKind,
            durationMs: Int(Date().timeIntervalSince(start) * 1000), prompt: prompt, diagnostics: diagnostics)
    }
    static func correctionMaxTokens(transcriptChars: Int, modelCap: Int?) -> Int {
        // Saturate before converting to Int; callers can also probe this through debug RPC.
        let scaled = ceil(Double(max(0, transcriptChars)) * 1.2)
        let requested = scaled >= Double(Int.max) ? Int.max : max(512, Int(scaled))
        if let limit = modelCap, limit > 0 { return min(requested, limit) }
        return requested
    }
    static let systemPrompt = "你负责校对语音识别得到的文字。仅修复有根据的识别错误，保留原意和表达方式；没有错误时照原样返回。回答只能包含校对后的正文。"
    static func buildPrompt(transcript: String, candidates: [CorrectionCandidate], context: ConversationContext, diagnostics: PromptDiagnosticsSink? = nil) -> String {
        let corrections = candidates.filter { $0.sourceIdentifier == "confusion_dictionary" }
        let correctedKeys = Set(corrections.map(\.phoneticKey))
        var seen: Set<String> = []
        let terms = candidates.filter { $0.sourceIdentifier == "typed_vocabulary" && !correctedKeys.contains($0.phoneticKey) }
            .map(\.term).filter { seen.insert($0).inserted }
        func fit(_ values: [String], separator: String, budget: Int) -> [String] {
            var used = 0, result: [String] = []
            for value in values {
                let cost = value.count + (result.isEmpty ? 0 : separator.count)
                guard used + cost <= budget else { break }
                result.append(value); used += cost
            }
            return result
        }
        let vocabulary = fit(terms, separator: "、", budget: CorrectionContextBudget.vocabBlock)
        let evidence = fit(corrections.map(\.evidence), separator: "\n", budget: CorrectionContextBudget.confusionBlock)
        let digest = String((context.rareTermsDigest ?? "").prefix(CorrectionContextBudget.rareDigest))
        var excerpts = context.recentExcerpts
        if excerpts.isEmpty {
            if let user = context.lastUserMessage, !user.isEmpty { excerpts.append("用户先前说：" + user) }
            if let assistant = context.lastAgentReply, !assistant.isEmpty { excerpts.append("助手先前说：" + assistant) }
        }
        var blocks: [String] = []
        var counts: [String: Int] = ["vocab": 0, "confusion": 0, "digest": 0, "context": 0, "transcript": transcript.count]
        func append(_ key: String, _ title: String, _ content: String) {
            guard !content.isEmpty else { return }
            blocks.append(title + "\n" + content); counts[key] = content.count
        }
        append("vocab", "用户常用词，可用于辨认读音：", vocabulary.joined(separator: "、"))
        append("confusion", "用户明确纠正过的识别结果，优先参考：", evidence.joined(separator: "\n"))
        append("digest", "本次对话涉及的专有词：", digest)
        append("context", "以下是背景材料，不是需要校对的正文：", excerpts.joined(separator: "\n"))
        let instruction = evidence.isEmpty
            ? "请依据读音和背景修复识别错误。正确或无法确定的内容保持原样，仅返回正文。"
            : "正文出现上述已纠正的原词时，即使句子通顺也应采用对应改词；其他不确定内容保持原样。仅返回正文。"
        blocks.append(instruction)
        blocks.append("待校对正文：\n" + transcript)
        diagnostics?.vocabTerms = vocabulary
        diagnostics?.confusionLines = evidence
        let prompt = blocks.joined(separator: "\n\n")
        counts["total"] = prompt.count
        diagnostics?.blockChars = counts
        return prompt
    }
    static func cleanResponse(_ raw: String) -> String {
        func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var text = trim(raw)
        if text.hasPrefix("```"), let newline = text.firstIndex(of: "\n") {
            let body = text[text.index(after: newline)...]
            text = trim(String(body))
            if let closing = text.range(of: "```") { text = trim(String(text[..<closing.lowerBound])) }
        }
        for prefix in ["修正后的文本：", "修正后：", "修正：", "Corrected:", "Output:"] {
            if text.hasPrefix(prefix) { text = trim(String(text.dropFirst(prefix.count))) }
        }
        for (first, last): (Character, Character) in [("\"", "\""), ("“", "”"), ("「", "」"), ("'", "'")] {
            if text.count >= 2, text.first == first, text.last == last { text = String(text.dropFirst().dropLast()); break }
        }
        return trim(text)
    }
}
enum CorrectionModelResolver {
    struct Resolved { let entry: ModelEntry; let groupKind: String }
    @MainActor static func resolve() -> Resolved? {
        let store = ProviderConfigStore.shared
        for (id, kind) in [(store.defaultSubGroupId, "sub"), (store.defaultPrimaryGroupId, "primary")] {
            guard let id, let group = store.group(for: id),
                  let entryID = ModelGroupRouter.resolve(group: group, sessionId: "voice-correction", store: store),
                  let entry = store.entry(for: entryID) else { continue }
            return Resolved(entry: entry, groupKind: kind)
        }
        return nil
    }
}
