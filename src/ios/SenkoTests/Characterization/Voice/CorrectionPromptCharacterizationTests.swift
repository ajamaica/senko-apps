import XCTest
@testable import Senko

/// Voice spec §10.5–§10.7 / §17.3 G15–G16: the correction prompt's block
/// structure and budgets, response cleaning, token cap, and the engine's
/// no-model outcomes. Wording is free to change (R3); these tests pin block
/// order, budgets, separators and the closing-instruction branch only.
final class CorrectionPromptCharacterizationTests: XCTestCase {

    private func vocab(_ term: String, key: String? = nil) -> Senko.CorrectionCandidate {
        Senko.CorrectionCandidate(phoneticKey: key ?? term.lowercased(), term: term, confidence: 0.5,
                            sourceIdentifier: "typed_vocabulary", evidence: term)
    }

    private func confusion(_ from: String, _ to: String, key: String) -> Senko.CorrectionCandidate {
        Senko.CorrectionCandidate(phoneticKey: key, term: to, confidence: 1, sourceIdentifier: "confusion_dictionary",
                            evidence: "\(from)→\(to)")
    }

    private func blocks(_ prompt: String) -> [String] { prompt.components(separatedBy: "\n\n") }

    func testEmptyEvidenceGivesInstructionThenTranscript() {
        let p = LLMCorrectionStrategy.buildPrompt(transcript: "原文内容", candidates: [], context: .empty)
        let b = blocks(p)
        XCTAssertEqual(b.count, 2, p)
        XCTAssertTrue(b[1].hasSuffix("原文内容"), "the transcript comes last")
        XCTAssertFalse(p.contains("→"))
    }

    func testBlockOrderVocabConfusionDigestContext() {
        var ctx = Senko.ConversationContext.empty
        ctx.rareTermsDigest = "Kubernetes、MediaServer"
        ctx.recentExcerpts = ["【用户·最新】第一句", "【AI·上一条】第二句"]
        let p = LLMCorrectionStrategy.buildPrompt(
            transcript: "T",
            candidates: [vocab("Senko"), vocab("Fold"), confusion("张山", "张三", key: "zhangshan")],
            context: ctx)
        let b = blocks(p)
        XCTAssertEqual(b.count, 6, p)
        XCTAssertTrue(b[0].hasSuffix("\nSenko、Fold"), b[0])
        XCTAssertTrue(b[1].hasSuffix("\n张山→张三"), b[1])
        XCTAssertTrue(b[2].hasSuffix("\nKubernetes、MediaServer"), b[2])
        XCTAssertTrue(b[3].hasSuffix("\n【用户·最新】第一句\n【AI·上一条】第二句"), b[3])
        XCTAssertTrue(b[5].hasSuffix("T"))
    }

    func testVocabTermAnsweredByConfusionIsOmitted() {
        let p = LLMCorrectionStrategy.buildPrompt(
            transcript: "T",
            candidates: [vocab("Linux", key: "linux"), vocab("Senko"), confusion("Linux", "senko", key: "linux")],
            context: .empty)
        let b = blocks(p)
        XCTAssertTrue(b[0].hasSuffix("\nSenko"), b[0])
        XCTAssertFalse(b[0].contains("Linux"))
    }

    func testDuplicateVocabTermsAreDeduped() {
        let p = LLMCorrectionStrategy.buildPrompt(transcript: "T", candidates: [vocab("A1"), vocab("A1"), vocab("B2")], context: .empty)
        XCTAssertTrue(blocks(p)[0].hasSuffix("\nA1、B2"))
    }

    func testClosingInstructionBranchesOnConfusionEvidence() {
        let without = blocks(LLMCorrectionStrategy.buildPrompt(transcript: "T", candidates: [vocab("Senko")], context: .empty))
        let with = blocks(LLMCorrectionStrategy.buildPrompt(transcript: "T", candidates: [confusion("a", "b", key: "k")], context: .empty))
        XCTAssertNotEqual(without[without.count - 2], with[with.count - 2], "the closing instruction differs")
        XCTAssertEqual(without.last, with.last, "the transcript block is the same")
        let other = blocks(LLMCorrectionStrategy.buildPrompt(transcript: "T", candidates: [], context: .empty))
        XCTAssertEqual(without[without.count - 2], other[other.count - 2], "vocab alone keeps the conservative closing")
    }

    func testVocabBudgetIs400Characters() {
        // 40 terms of 9 chars: cost 9 + 39×10 = 399 fits; a 41st does not.
        let terms = (0..<41).map { String(format: "Term%05d", $0) }
        let p = LLMCorrectionStrategy.buildPrompt(transcript: "T", candidates: terms.map { vocab($0) }, context: .empty)
        let line = blocks(p)[0].components(separatedBy: "\n").last ?? ""
        XCTAssertEqual(line.components(separatedBy: "、").count, 40)
        XCTAssertEqual(line.count, 399)
    }

    func testConfusionBudgetIs800Characters() {
        // Each evidence line is 99 chars; 8 lines cost 8×99 + 7 = 799, a 9th would not fit.
        let lines = (0..<9).map { i -> Senko.CorrectionCandidate in
            let from = String(repeating: "x", count: 48) + "\(i)"
            let to = String(repeating: "y", count: 49)
            return confusion(from, to, key: "k\(i)")
        }
        XCTAssertEqual(lines[0].evidence.count, 99)
        let p = LLMCorrectionStrategy.buildPrompt(transcript: "T", candidates: lines, context: .empty)
        let block = blocks(p)[0].components(separatedBy: "\n").dropFirst()
        XCTAssertEqual(block.count, 8)
    }

    func testDigestIsReClampedTo200() {
        var ctx = Senko.ConversationContext.empty
        ctx.rareTermsDigest = String(repeating: "龘", count: 250)
        let p = LLMCorrectionStrategy.buildPrompt(transcript: "T", candidates: [], context: ctx)
        XCTAssertEqual(blocks(p)[0].components(separatedBy: "\n").last?.count, 200)
    }

    func testLegacyTwoFieldContext() {
        var ctx = Senko.ConversationContext.empty
        ctx.lastUserMessage = "U said"
        ctx.lastAgentReply = "A replied"
        let b = blocks(LLMCorrectionStrategy.buildPrompt(transcript: "T", candidates: [], context: ctx))
        let lines = b[0].components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 3, b[0])
        XCTAssertTrue(lines[1].hasSuffix("U said"))
        XCTAssertTrue(lines[2].hasSuffix("A replied"))
    }

    func testMaxTokens() {
        XCTAssertEqual(LLMCorrectionStrategy.correctionMaxTokens(transcriptChars: 100, modelCap: nil), 512)
        XCTAssertEqual(LLMCorrectionStrategy.correctionMaxTokens(transcriptChars: 1000, modelCap: nil), 1200)
        XCTAssertEqual(LLMCorrectionStrategy.correctionMaxTokens(transcriptChars: 1000, modelCap: 800), 800)
    }

    func testCleanResponse() {
        let c = LLMCorrectionStrategy.cleanResponse
        XCTAssertEqual(c("  plain  "), "plain")
        XCTAssertEqual(c("```\n张三说\n```"), "张三说")
        XCTAssertEqual(c("```text\n第一行\n第二行\n```\ntrailing"), "第一行\n第二行")
        XCTAssertEqual(c("修正后：张三"), "张三")
        XCTAssertEqual(c("Corrected: fixed"), "fixed")
        XCTAssertEqual(c("“引号”"), "引号")
        XCTAssertEqual(c("「括号」"), "括号")
        XCTAssertEqual(c("\"quoted\""), "quoted")
        XCTAssertEqual(c("\"open only"), "\"open only")
        XCTAssertEqual(c(""), "")
    }

    // MARK: Engine outcomes without a model (G15)

    func testEngineEmptyInput() async {
        let s = await VoiceCorrectionEngine.shared.correct(transcript: "   ", locale: "zh", context: .empty,
                                                           persistEvent: false, trigger: "test")
        XCTAssertFalse(s.hasChange)
        XCTAssertEqual(s.rejectedReason, "empty_input")
        XCTAssertEqual(s.modelGroupUsed, "none")
        XCTAssertEqual(s.corrected, s.original)
    }

    func testDryRunBuildsPromptWithoutAModel() async {
        let r = await VoiceCorrectionEngine.shared.dryRun(transcript: "张山说今天开会", locale: "zh", context: .empty)
        XCTAssertTrue(r.prompt.hasSuffix("张山说今天开会"))
        XCTAssertFalse(r.tokens.isEmpty)
    }
}
