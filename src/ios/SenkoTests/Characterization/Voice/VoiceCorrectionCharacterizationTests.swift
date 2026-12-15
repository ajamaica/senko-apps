import XCTest
@testable import Senko

/// Voice spec §10.1, §10.8–§10.10, §10.13 / §17.3 G11, G13: phonetic keys,
/// diff helpers, vocabulary filter, rarity scorer, context builder and
/// truncator. Replaces the OpenMinis `VoiceCorrectionTests`.
final class VoiceCorrectionCharacterizationTests: XCTestCase {
    private let zh = PinyinNormalizer.shared

    // MARK: Phonetic keys (G11)

    func testPinyinKeys() {
        XCTAssertEqual(zh.normalize("张三"), "zhangsan")
        XCTAssertEqual(zh.normalize("张山"), "zhangshan")
        XCTAssertEqual(zh.normalize("iPhone手机"), "iphoneshouji")
        XCTAssertEqual(zh.normalize("  "), "")
        XCTAssertEqual(zh.normalize(""), "")
        XCTAssertEqual(zh.normalize("在线 再现"), "zaixianzaixian")
        XCTAssertEqual(zh.normalize("Linux 2.0"), "linux2.0")
    }

    func testSimilarityAndLevenshtein() {
        XCTAssertEqual(PinyinNormalizer.similarity("zhangsan", "zhangshan"), 1 - 1.0 / 9, accuracy: 1e-9)
        XCTAssertEqual(PinyinNormalizer.similarity("abc", "abd"), 2.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(PinyinNormalizer.similarity("", ""), 1)
        XCTAssertEqual(PinyinNormalizer.similarity("a", ""), 0)
        XCTAssertEqual(PinyinNormalizer.similarity("same", "same"), 1)
        XCTAssertEqual(PinyinNormalizer.levenshtein(Array("kitten"), Array("sitting")), 3)
        XCTAssertEqual(PinyinNormalizer.levenshtein([], Array("abc")), 3)
    }

    func testLocaleRegistry() {
        XCTAssertEqual(PhoneticNormalizerRegistry.normalizedLocaleKey("zh-Hans-CN"), "zh")
        XCTAssertEqual(PhoneticNormalizerRegistry.normalizedLocaleKey("ZH_tw"), "zh")
        XCTAssertEqual(PhoneticNormalizerRegistry.normalizedLocaleKey("en-US"), "en")
        XCTAssertEqual(PhoneticNormalizerRegistry.normalizedLocaleKey(""), "")
        XCTAssertNotNil(PhoneticNormalizerRegistry.normalizer(for: "zh-CN"))
        XCTAssertEqual(PhoneticNormalizerRegistry.normalizer(for: "zh-CN")?.locale, "zh")
        XCTAssertNil(PhoneticNormalizerRegistry.normalizer(for: "en-US"))
        XCTAssertNil(PhoneticNormalizerRegistry.normalizer(for: "ja"))
    }

    // MARK: Diff helpers (G11)

    func testLCSOperations() {
        XCTAssertEqual(LCSDiff.diff(["a", "b", "c"], ["a", "x", "c"]),
                       [.equal(["a"]), .replace(old: ["b"], new: ["x"]), .equal(["c"])])
        XCTAssertEqual(LCSDiff.diff(["a", "b"], ["a", "b"]), [.equal(["a", "b"])])
        XCTAssertEqual(LCSDiff.diff([], []), [])
        XCTAssertEqual(LCSDiff.diff([], ["n"]), [.insert(["n"])])
        XCTAssertEqual(LCSDiff.diff(["o"], []), [.delete(["o"])])
        XCTAssertEqual(LCSDiff.diff(["a", "c"], ["a", "b", "c"]), [.equal(["a"]), .insert(["b"]), .equal(["c"])])
        XCTAssertEqual(LCSDiff.diff(["a", "b", "c"], ["a", "c"]), [.equal(["a"]), .delete(["b"]), .equal(["c"])])
    }

    private func pairs(_ a: String, _ b: String) -> [[String]] {
        VoiceCorrectionDiff.tokenPairs(from: a, to: b).map { [$0.from, $0.to] }
    }

    func testTokenPairs() {
        XCTAssertEqual(pairs("张山说今天下雨", "张三说今天下雨"), [["张山说", "张三说"]], "pairs follow the segmenter's tokens")
        XCTAssertEqual(pairs("一样的文本", "一样的文本"), [])
        XCTAssertEqual(pairs("你好", "你好，"), [], "insert-only yields no pair")
        XCTAssertEqual(pairs("open the media s", "open the media server"), [["s", "server"]])
    }

    func testTokenPairsSkipLopsidedReplacements() {
        // Longer/shorter length ratio above 8 yields no pair.
        XCTAssertEqual(pairs("a b", "a abcdefghij"), [])
    }

    func testCharChangeRatio() {
        XCTAssertEqual(VoiceCorrectionDiff.charChangeRatio(from: "张山说话", to: "张三说话"), 0.25, accuracy: 1e-9)
        XCTAssertGreaterThan(VoiceCorrectionDiff.charChangeRatio(from: "今天天气很好", to: "完全不同的一句话"), 0.5)
        XCTAssertEqual(VoiceCorrectionDiff.charChangeRatio(from: "same", to: "same"), 0)
    }

    // MARK: Vocabulary filter (G13)

    private func verdict(_ term: String, _ tag: String? = nil) -> String {
        switch VocabularyFilter.evaluate(term: term, posTag: tag) {
        case .accepted(let score, let b):
            return "accepted(\(score)) rank=\(b.backgroundRank) pos=\(b.posTag) latin=\(b.hasLatinOrDigit) len=\(b.lengthOk)"
        case .rejected(let reason):
            return "rejected(\(reason))"
        }
    }

    func testFilterRejectReasons() {
        XCTAssertEqual(verdict("我们"), "rejected(stopword_blacklist)")
        XCTAssertEqual(verdict("The"), "rejected(stopword_blacklist)", "English function words, case-insensitive")
        XCTAssertEqual(verdict("a"), "rejected(stopword_blacklist)")
        XCTAssertEqual(verdict("丞"), "rejected(too_short)")
        XCTAssertEqual(verdict("一二三四五六七八九十百千万"), "rejected(too_long)")
        XCTAssertEqual(verdict("2024"), "rejected(no_lexical_content)")
        XCTAssertEqual(verdict("..."), "rejected(no_lexical_content)")
    }

    func testFilterScoreBreakdown() {
        XCTAssertEqual(verdict("CppJieba"), "accepted(3) rank=2 pos=0 latin=1 len=0")
        XCTAssertEqual(verdict("张三丰", "nr"), "accepted(5) rank=2 pos=2 latin=0 len=1")
        XCTAssertEqual(verdict("张三说"), "accepted(3) rank=2 pos=0 latin=0 len=1", "CJK numerals are not digits")
        XCTAssertEqual(verdict("M2芯片"), "accepted(4) rank=2 pos=0 latin=1 len=1")
    }

    func testFilterCandidatesCountOccurrences() {
        let found = VocabularyFilter.candidates(in: "Senko Senko 好")
        let senko = found.first { $0.0 == "Senko" }
        XCTAssertEqual(senko?.1, 2)
    }

    // MARK: Rarity scorer (G13)

    private func rarity(_ term: String, rank: Int? = nil) -> Int {
        RareContentScorer.score(term: term, rank: { _ in rank })
    }

    func testRarityScores() {
        XCTAssertEqual(rarity(""), 0)
        XCTAssertEqual(rarity("   "), 0)
        XCTAssertEqual(rarity(String(repeating: "a", count: 25)), 0, "longer than 24")
        XCTAssertEqual(rarity("1234"), 0, "no letter or CJK")
        XCTAssertEqual(rarity("Senko", rank: 5), 0, "in the background list")
        XCTAssertEqual(rarity("M2芯片"), 90, "CJK + ASCII letters")
        XCTAssertEqual(rarity("gpt4"), 90, "letters with a digit")
        XCTAssertEqual(rarity("iPhone"), 90, "interior uppercase")
        XCTAssertEqual(rarity("API"), 90, "all caps")
        XCTAssertEqual(rarity("read_file"), 90, "joiner")
        XCTAssertEqual(rarity("hello"), 20)
        XCTAssertEqual(rarity("Привет"), 0, "other scripts")
        XCTAssertEqual(rarity("的"), 0, "common single hanzi")
        XCTAssertEqual(rarity("龘"), 75, "rare single hanzi")
        XCTAssertEqual(rarity("我们"), 40, "multi-char of common hanzi")
        XCTAssertEqual(rarity("龘龘"), 90)
        XCTAssertEqual(RareContentScorer.digestThreshold, 40)
        XCTAssertEqual(RareContentScorer.strongThreshold, 60)
    }

    // MARK: Context builder (G13)

    func testBuilderEmpty() {
        let ctx = CorrectionContextBuilder.build(messages: [], rankProvider: { _ in nil })
        XCTAssertTrue(ctx.isEmpty)
        XCTAssertEqual(ctx, .empty)
    }

    func testBuilderDigestAndGroundingExcerpts() {
        let messages = [
            CorrectionSourceMessage(role: .user, text: "我想部署 MediaServer 到 NAS。"),
            CorrectionSourceMessage(role: .assistant, text: "好的，先确认 Docker 版本。然后再说。"),
        ]
        let ctx = CorrectionContextBuilder.build(messages: messages, rankProvider: { _ in nil })
        XCTAssertFalse(ctx.isEmpty)
        let digest = try? XCTUnwrap(ctx.rareTermsDigest)
        XCTAssertTrue(digest?.contains("MediaServer") == true, digest ?? "nil")
        XCTAssertTrue(digest?.contains("、") == true, "joined by an ideographic comma")
        XCTAssertLessThanOrEqual(digest?.count ?? 0, 200)
        XCTAssertEqual(ctx.recentExcerpts.count, 2)
        XCTAssertTrue(ctx.recentExcerpts[0].hasPrefix("【用户·"), ctx.recentExcerpts[0])
        XCTAssertTrue(ctx.recentExcerpts[1].hasPrefix("【AI·"), ctx.recentExcerpts[1])
    }

    /// A term that doesn't fit the digest no longer ends it: a shorter,
    /// lower-ranked term that still fits is kept.
    func testBuilderDigestKeepsShorterTermsAfterOneThatDoesNotFit() {
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        func term(_ index: Int, length: Int) -> String {
            "T\(letters[index])1" + String(repeating: letters[index], count: length - 3)
        }
        // Seen twice: 7 × 24 + 20 characters plus 7 separators = 195 of 200.
        let common = (0..<7).map { term($0, length: 24) } + [term(7, length: 20)]
        let tooLong = term(8, length: 10)
        let fits = term(9, length: 3)
        let shared = common.joined(separator: " 和 ")
        let messages = [
            CorrectionSourceMessage(role: .user, text: "\(shared)。"),
            CorrectionSourceMessage(role: .assistant, text: "\(shared)。还有 \(tooLong) 和 \(fits)。"),
        ]
        // Every Chinese filler word counts as common, so only the test terms score.
        let ctx = CorrectionContextBuilder.build(messages: messages, rankProvider: { term in
            term.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } ? 1 : nil
        })
        let digest = ctx.rareTermsDigest ?? ""
        XCTAssertTrue(common.allSatisfy(digest.contains), digest)
        XCTAssertFalse(digest.contains(tooLong), digest)
        XCTAssertTrue(digest.contains(fits), digest)
        XCTAssertEqual(digest.count, 199)
    }

    func testBuilderBudgets() {
        let long = (0..<40).map { "第\($0)句提到 Kubernetes\($0) 集群。" }.joined()
        let messages = (0..<20).map { CorrectionSourceMessage(role: $0 % 2 == 0 ? .user : .assistant, text: long) }
        let ctx = CorrectionContextBuilder.build(messages: messages, rankProvider: { _ in nil })
        XCTAssertLessThanOrEqual(ctx.rareTermsDigest?.count ?? 0, 200)
        XCTAssertLessThanOrEqual(ctx.recentExcerpts.joined().count, 4800)
        XCTAssertLessThanOrEqual((ctx.rareTermsDigest?.count ?? 0) + ctx.recentExcerpts.joined().count, 5000)
        XCTAssertLessThanOrEqual(ctx.recentExcerpts.count, 12, "at most 12 messages scanned")
        XCTAssertEqual(CorrectionContextBudget.messageContextTotal, 5000)
        XCTAssertEqual(CorrectionContextBudget.rareDigest, 200)
        XCTAssertEqual(CorrectionContextBudget.messageExcerpts, 4800)
        XCTAssertEqual(CorrectionContextBudget.perMessageExcerpt, 600)
        XCTAssertEqual(CorrectionContextBudget.groundingExcerpt, 500)
        XCTAssertEqual(CorrectionContextBudget.confusionBlock, 800)
        XCTAssertEqual(CorrectionContextBudget.vocabBlock, 400)
    }

    func testBuilderNeverCutsASentenceExceptTheFirstPick() {
        let sentence = "这是一个比较长的句子用来测试边界Kubernetes。"
        let text = String(repeating: sentence, count: 60)
        let ctx = CorrectionContextBuilder.build(messages: [CorrectionSourceMessage(role: .user, text: text)],
                                                 rankProvider: { _ in nil })
        let line = try? XCTUnwrap(ctx.recentExcerpts.first)
        let body = line.map { String($0.drop(while: { $0 != "】" }).dropFirst()) } ?? ""
        XCTAssertTrue(body.hasSuffix("。"), "ends on a whole sentence: \(body.suffix(20))")
        XCTAssertLessThanOrEqual(body.count, 500)
    }

    // MARK: Truncator (§10.13)

    func testTruncator() {
        XCTAssertEqual(ConversationContextTruncator.truncate("  short  ", softLimit: 10, hardCeiling: 20),
                       .init(text: "short", wasTruncated: false))
        XCTAssertEqual(ConversationContextTruncator.truncate("", softLimit: 10, hardCeiling: 20),
                       .init(text: "", wasTruncated: false))
        XCTAssertEqual(ConversationContextTruncator.truncate("0123456789", softLimit: 10, hardCeiling: 20),
                       .init(text: "0123456789", wasTruncated: false), "exactly at the limit")
        XCTAssertEqual(ConversationContextTruncator.truncate("0123456789abc。defghijklmn", softLimit: 10, hardCeiling: 20),
                       .init(text: "0123456789abc。…", wasTruncated: true))
        XCTAssertEqual(ConversationContextTruncator.truncate("0123456789abcdefghijklmn。z", softLimit: 10, hardCeiling: 20),
                       .init(text: "0123456789…", wasTruncated: true), "no terminator within the ceiling")
    }

    // MARK: Edge inputs (self-review)

    func testTruncatorOddLimits() {
        XCTAssertEqual(ConversationContextTruncator.truncate("abc", softLimit: -5, hardCeiling: -1),
                       .init(text: "…", wasTruncated: true), "negative limits clamp to 0 instead of trapping")
        XCTAssertEqual(ConversationContextTruncator.truncate("0123456789abc。", softLimit: 10, hardCeiling: 3),
                       .init(text: "0123456789…", wasTruncated: true), "ceiling under the soft limit")
        let huge = String(repeating: "很长的消息", count: 2000)
        let cut = ConversationContextTruncator.truncate(huge)
        XCTAssertTrue(cut.wasTruncated)
        XCTAssertEqual(cut.text.count, ConversationContextTruncator.defaultSoftLimit + 1)
    }

    func testLevenshteinSharedEdgesAndLongText() {
        XCTAssertEqual(PinyinNormalizer.levenshtein(Array("abcXdef"), Array("abcYYdef")), 2)
        XCTAssertEqual(PinyinNormalizer.levenshtein(Array("aaa"), Array("aa")), 1)
        XCTAssertEqual(PinyinNormalizer.levenshtein(Array("ab"), Array("ab")), 0)
        let long = String(repeating: "今天天气很好", count: 1700)
        XCTAssertEqual(VoiceCorrectionDiff.charChangeRatio(from: long, to: long + "。"),
                       1.0 / Double(long.count + 1), accuracy: 1e-12)
        XCTAssertEqual(VoiceCorrectionDiff.charChangeRatio(from: "", to: ""), 0)
        XCTAssertEqual(VoiceCorrectionDiff.charChangeRatio(from: "", to: "👨‍👩‍👧"), 1)
    }

    func testLCSFallsBackForHugeInputs() {
        let old = (0..<2100).map { "t\($0)" }
        var new = old
        new[1000] = "x"
        XCTAssertGreaterThan(old.count * new.count, LCSDiff.maxTableCells)
        XCTAssertEqual(LCSDiff.diff(old, new), [
            .equal(Array(old[..<1000])), .replace(old: ["t1000"], new: ["x"]), .equal(Array(old[1001...])),
        ])
        XCTAssertEqual(LCSDiff.coarseDiff(["a", "b"], ["a", "b"]), [.equal(["a", "b"])])
        XCTAssertEqual(LCSDiff.coarseDiff(["a", "a"], ["a"]), [.equal(["a"]), .delete(["a"])])
    }

    func testOddUnicodeAndEmptyInputs() {
        XCTAssertEqual(zh.normalize(""), "")
        XCTAssertEqual(zh.normalize(" \n\t "), "")
        _ = zh.normalize("👨‍👩‍👧 é\u{301} 𠮷")
        XCTAssertEqual(RareContentScorer.score(term: "", rank: { _ in nil }), 0)
        XCTAssertEqual(RareContentScorer.score(term: "👨‍👩‍👧", rank: { _ in nil }), 0)
        XCTAssertEqual(RareContentScorer.score(term: String(repeating: "龘", count: 25), rank: { _ in nil }), 0)
        XCTAssertEqual(VocabularyFilter.evaluate(term: "", posTag: nil, rank: { _ in nil }), .rejected(reason: "too_short"))
        XCTAssertEqual(VocabularyFilter.evaluate(term: "!!", posTag: nil, rank: { _ in nil }),
                       .rejected(reason: "no_lexical_content"))
        XCTAssertFalse(CorrectionAdmission.judge(from: "", to: "", normalizer: zh, sentenceLength: 0).isAdmitted)
        XCTAssertFalse(CorrectionAdmission.judge(from: "张三说今天有空了", to: "张山说明天有空了",
                                                  normalizer: zh, sentenceLength: -3).isAdmitted,
                       "a bogus sentence length counts as the whole sentence")
        XCTAssertTrue(VoiceCorrectionDiff.tokenPairs(from: "", to: "").isEmpty)
        XCTAssertTrue(BackgroundWordFrequency(contents: "").count == 0)
        XCTAssertEqual(BackgroundWordFrequency(contents: "# version: x\n词 notanumber\n词 99999999999999999999999\n词 7").rank(of: "词"), 7)
    }

    func testBuilderHugeAndBlankMessages() {
        let huge = String(repeating: "部署MediaServer到NAS上。", count: 600)
        let messages = [
            CorrectionSourceMessage(role: .user, text: "   "),
            CorrectionSourceMessage(role: .assistant, text: huge),
            CorrectionSourceMessage(role: .user, text: ""),
        ]
        let ctx = CorrectionContextBuilder.build(messages: messages, rankProvider: { _ in nil })
        XCTAssertEqual(ctx.mining.scannedMessageCount, 3)
        XCTAssertGreaterThanOrEqual(ctx.mining.buildMs, 0)
        XCTAssertLessThanOrEqual(ctx.recentExcerpts.joined().count, CorrectionContextBudget.messageExcerpts)
        XCTAssertLessThanOrEqual(ctx.rareTermsDigest?.count ?? 0, CorrectionContextBudget.rareDigest)
    }

    // MARK: Tunables (§10.4)

    func testTunables() {
        XCTAssertEqual(VoiceCorrectionConfig.minConfusionConfidence, 0.3)
        XCTAssertEqual(VoiceCorrectionConfig.maxCandidates, 20)
        XCTAssertEqual(VoiceCorrectionConfig.retrievalBudgetMs, 80)
        XCTAssertEqual(VoiceCorrectionConfig.correctionBudgetMs, 5000)
        XCTAssertEqual(VoiceCorrectionConfig.maxCharChangeRatio, 0.5)
    }
}
