#if DEBUG
    import XCTest
    @testable import Senko

    final class VoiceInputCaptureTests: XCTestCase {
        func testWavHeaderParse_16kMono() {
            FrozenVoiceCaptureContracts.verify("testWavHeaderParse_16kMono")
        }

        func testWavHeaderParse_48kMatchesCaptureRate() {
            FrozenVoiceCaptureContracts.verify("testWavHeaderParse_48kMatchesCaptureRate")
        }

        func testNonWavYieldsZeroedFormat() {
            FrozenVoiceCaptureContracts.verify("testNonWavYieldsZeroedFormat")
        }

        func testDictShape_metadataAndAudioToggle() {
            FrozenVoiceCaptureContracts.verify("testDictShape_metadataAndAudioToggle")
        }

        func testRingBoundedToFiveNewestLast() {
            FrozenVoiceCaptureContracts.verify("testRingBoundedToFiveNewestLast")
        }

        func testFrozenVoiceCaptureContracts() {
            FrozenVoiceCaptureContracts.verify(nil)
        }
    }
#endif
