import XCTest

@testable import Senko

final class TextSegmenterTests: XCTestCase {
    func testIsMajorityChinese_pureHanzi() {
        FrozenSegmentationContracts.verify("testIsMajorityChinese_pureHanzi")
    }

    func testIsMajorityChinese_mixedBelowThreshold() {
        FrozenSegmentationContracts.verify("testIsMajorityChinese_mixedBelowThreshold")
    }

    func testIsMajorityChinese_mixedChineseWithEnglish() {
        FrozenSegmentationContracts.verify("testIsMajorityChinese_mixedChineseWithEnglish")
    }

    func testIsMajorityChinese_pureEnglish() {
        FrozenSegmentationContracts.verify("testIsMajorityChinese_pureEnglish")
    }

    func testIsMajorityChinese_japanese() {
        FrozenSegmentationContracts.verify("testIsMajorityChinese_japanese")
    }

    func testIsMajorityChinese_empty() {
        FrozenSegmentationContracts.verify("testIsMajorityChinese_empty")
    }

    func testSegment_empty() {
        FrozenSegmentationContracts.verify("testSegment_empty")
    }

    func testSegment_whitespaceOnly() {
        FrozenSegmentationContracts.verify("testSegment_whitespaceOnly")
    }

    func testSegment_englishUsesNLTokenizer() {
        FrozenSegmentationContracts.verify("testSegment_englishUsesNLTokenizer")
    }

    func testSegment_englishSentence() {
        FrozenSegmentationContracts.verify("testSegment_englishSentence")
    }

    func testSegment_singleChar() {
        FrozenSegmentationContracts.verify("testSegment_singleChar")
    }

    func testSegment_chineseSentence() {
        FrozenSegmentationContracts.verify("testSegment_chineseSentence")
    }

    func testSegment_chineseAmbiguity_wedding() {
        FrozenSegmentationContracts.verify("testSegment_chineseAmbiguity_wedding")
    }

    func testSegment_chineseAmbiguity_pingpong() {
        FrozenSegmentationContracts.verify("testSegment_chineseAmbiguity_pingpong")
    }

    func testSegment_chineseProperNouns() {
        FrozenSegmentationContracts.verify("testSegment_chineseProperNouns")
    }

    func testSegmentForSearch_chineseFinerGranularity() {
        FrozenSegmentationContracts.verify("testSegmentForSearch_chineseFinerGranularity")
    }

    func testPerformance_10kChineseCharacters() {
        FrozenSegmentationContracts.verify("testPerformance_10kChineseCharacters")
        do {
            let text = try FrozenSegmentationContracts.performanceInput()
            measure {
                _ = TextSegmenter.shared.segment(text)
            }
        } catch {
            XCTFail("Missing performance input: \(error)")
        }
    }

    func testFrozenSegmentationContracts() {
        FrozenSegmentationContracts.verify(nil)
    }
}
