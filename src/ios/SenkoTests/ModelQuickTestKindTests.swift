import XCTest
@testable import Senko

final class ModelQuickTestKindTests: XCTestCase {
    func testDebugRPCProbeKindsKeepTheirRawValuesAndOrder() {
        XCTAssertEqual(ModelQuickTestSheet.Kind.allCases.map(\.rawValue), ["text", "imageGen", "speechOut", "transcription"])
    }
}
