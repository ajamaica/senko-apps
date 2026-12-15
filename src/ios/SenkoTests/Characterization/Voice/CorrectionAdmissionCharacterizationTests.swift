import XCTest
@testable import Senko

/// Voice spec §10.11 / §17.3 G12: is an edit span an ASR-style mistake?
/// One case per verdict plus the debug-visible reason tags. Replaces the
/// OpenMinis `CorrectionAdmissionTests`.
final class CorrectionAdmissionCharacterizationTests: XCTestCase {
    private let zh = PinyinNormalizer.shared

    private func judge(_ from: String, _ to: String, len: Int = 10) -> CorrectionAdmission.Verdict {
        CorrectionAdmission.judge(from: from, to: to, normalizer: zh, sentenceLength: len)
    }

    private func reason(_ from: String, _ to: String, len: Int = 10) -> String { judge(from, to, len: len).reason }

    func testTooGlobalComesFirst() {
        XCTAssertEqual(reason("张山说今天有空了", "张三说明天有空了", len: 9), "too_global(loc=0.89)")
        XCTAssertFalse(judge("张山说今天有空了", "张三说明天有空了", len: 9).isAdmitted)
        XCTAssertEqual(reason("张山说今天有空了", "张三说明天有空了", len: 0), "too_global(loc=1.00)",
                       "sentence length 0 counts as locality 1")
        XCTAssertEqual(reason("张山", "张三", len: 4), "homophone(sim=0.89)", "0.5 is local enough")
    }

    func testLongSpanInsideALongerSentenceIsJudgedBySound() {
        XCTAssertTrue(reason("张山说今天有空了", "张三说明天有空了", len: 20).hasPrefix("homophone(sim="))
    }

    func testTermThatIsTheWholeTextIsJudgedBySound() {
        XCTAssertEqual(reason("石塘", "食堂", len: 2), "homophone(sim=1.00)")
        XCTAssertTrue(judge("石塘", "食堂", len: 2).isAdmitted)
        XCTAssertEqual(reason("张山", "张三", len: 0), "homophone(sim=0.89)", "a term skips the locality guard")
        for len in [2, 3] {
            XCTAssertTrue(reason("吃饭", "看电影", len: len).hasPrefix("reword(sim="), "len \(len)")
            XCTAssertFalse(judge("吃饭", "看电影", len: len).isAdmitted)
        }
    }

    func testTermLengthBoundary() {
        XCTAssertTrue(reason("张山说今天有", "张三说今天有", len: 6).hasPrefix("homophone(sim="), "six characters is a term")
        XCTAssertTrue(reason(" 张山说今天有 ", "张三说今天有", len: 6).hasPrefix("homophone(sim="), "measured after trimming")
        XCTAssertEqual(reason("张山说今天有空", "张三说今天有空", len: 7), "too_global(loc=1.00)")
        XCTAssertEqual(reason("张山说今天有", "张三说今天有空", len: 7), "too_global(loc=1.00)",
                       "both sides must be terms")
    }

    func testReorder() {
        XCTAssertEqual(reason("ab", "ba"), "reorder")
        XCTAssertEqual(reason("上海 北京", "北京上海"), "reorder", "whitespace is ignored in the character bag")
        XCTAssertFalse(judge("ab", "ba").isAdmitted)
    }

    func testHomophone() {
        XCTAssertEqual(reason("张山", "张三"), "homophone(sim=0.89)")
        XCTAssertEqual(reason("在线", "再现"), "homophone(sim=1.00)")
        XCTAssertTrue(judge("张山", "张三").isAdmitted)
    }

    func testDigitNormalization() {
        XCTAssertEqual(reason("十七", "17"), "digit_norm")
        XCTAssertEqual(reason("iPhone十五", "iPhone15", len: 20), "digit_norm")
        XCTAssertTrue(judge("十七", "17").isAdmitted)
    }

    func testAcronym() {
        XCTAssertEqual(reason("MediaS", "Media Server", len: 20), "acronym")
        XCTAssertTrue(judge("MediaS", "Media Server", len: 20).isAdmitted)
    }

    func testLatinPhonetic() {
        XCTAssertEqual(reason("linux", "senko"), "latin_phonetic")
        XCTAssertTrue(judge("linux", "senko").isAdmitted)
    }

    func testReword() {
        XCTAssertEqual(reason("cursor", "claude"), "reword(sim=0.17)")
        XCTAssertFalse(judge("cursor", "claude").isAdmitted)
        XCTAssertTrue(reason("挂载", "规则").hasPrefix("reword(sim="))
    }

    func testHelpers() {
        XCTAssertTrue(CorrectionAdmission.isPureReorder("abc", "cab"))
        XCTAssertFalse(CorrectionAdmission.isPureReorder("abc", "abc"))
        XCTAssertFalse(CorrectionAdmission.isPureReorder("abc", "abd"))
        XCTAssertTrue(CorrectionAdmission.isAcronymRelated("ms", "mediaserver"))
        XCTAssertFalse(CorrectionAdmission.isAcronymRelated("sm", "mediaserver"))
        XCTAssertFalse(CorrectionAdmission.isAcronymRelated("", "mediaserver"))
        XCTAssertFalse(CorrectionAdmission.isAcronymRelated("abc", "abc"))
        XCTAssertTrue(CorrectionAdmission.isDigitTermNormalization("三", "3"))
        XCTAssertFalse(CorrectionAdmission.isDigitTermNormalization("三", "三"))
        XCTAssertTrue(CorrectionAdmission.isDigitTermNormalization("十3", "13"), "the digit side lacks Chinese numerals")
        XCTAssertTrue(CorrectionAdmission.isDigitTermNormalization("13", "十3"), "either argument order")
        XCTAssertTrue(CorrectionAdmission.isLatinOrigin("Media-Server_2.0"))
        XCTAssertFalse(CorrectionAdmission.isLatinOrigin("123"), "needs a letter")
        XCTAssertFalse(CorrectionAdmission.isLatinOrigin("挂载"))
        XCTAssertTrue(CorrectionAdmission.isLatinPhoneticSimilar("linux", "senko"))
        XCTAssertFalse(CorrectionAdmission.isLatinPhoneticSimilar("linux", "sea"), "vowel-group counts differ")
    }

    func testChineseOriginalsStayOnThePinyinPath() {
        // Pinyin of 挂载/规则 would be Latin keys, but the originals are not Latin,
        // so the Latin-phonetic rule cannot admit them.
        XCTAssertFalse(judge("挂载", "规则").isAdmitted)
    }

    func testConfigThresholds() {
        XCTAssertEqual(CorrectionAdmission.Config.phoneticSimilarity, 0.6)
        XCTAssertEqual(CorrectionAdmission.Config.maxEditLocality, 0.6)
        XCTAssertEqual(CorrectionAdmission.Config.maxTermLength, 6)
        XCTAssertEqual(CorrectionAdmission.Config.maxAcronymLengthFraction, 0.9)
        XCTAssertEqual(CorrectionAdmission.Config.latinSkeletonSimilarity, 0.30)
    }
}
