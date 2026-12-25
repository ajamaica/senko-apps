#if DEBUG
    import XCTest
    @testable import Senko

    final class VoiceInputCaptureTests: XCTestCase {
        func testFrozenVoiceCaptureContracts() {
            FrozenVoiceCaptureContracts.verify(nil)
        }
    }
#endif
