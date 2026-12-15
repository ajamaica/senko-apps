#if DEBUG
import XCTest
@testable import Senko

final class FrameRateWindowTests: XCTestCase {
    func testNoSamplesReadsAsZeros() {
        XCTAssertEqual(FrameRateWindow().label, "FPS:0/0/0/0")
    }

    func testTheFirstFrameOnlyOpensTheWindow() {
        var window = FrameRateWindow()
        XCTAssertFalse(window.recordFrame(at: 100))
        XCTAssertTrue(window.samples.isEmpty)
    }

    func testFramesInsideAWindowAddNoSample() {
        var window = FrameRateWindow()
        window.recordFrame(at: 0)
        for frame in 1...29 {
            XCTAssertFalse(window.recordFrame(at: Double(frame) / 60))
        }
        XCTAssertTrue(window.samples.isEmpty)
    }

    func testAFullWindowAddsOneSample() {
        var window = FrameRateWindow()
        window.recordFrame(at: 0)
        for frame in 1...29 { window.recordFrame(at: Double(frame) / 60) }
        XCTAssertTrue(window.recordFrame(at: 0.5))
        XCTAssertEqual(window.samples, [60])
        XCTAssertEqual(window.label, "FPS:60/60/60/0")
    }

    func testALongWindowDividesByItsRealLength() {
        var window = FrameRateWindow()
        window.recordFrame(at: 0)
        XCTAssertTrue(window.recordFrame(at: 4))
        XCTAssertEqual(window.samples, [0])
    }

    func testTheNextWindowStartsWhereTheLastEnded() {
        var window = FrameRateWindow()
        window.recordFrame(at: 0)
        window.recordFrame(at: 0.5)
        XCTAssertFalse(window.recordFrame(at: 0.9))
        XCTAssertTrue(window.recordFrame(at: 1.0))
        XCTAssertEqual(window.samples, [2, 4])
    }

    func testOnlySamplesUnderTheThresholdCountAsDrops() {
        var window = FrameRateWindow()
        window.recordFrame(at: 0)
        var time = 0.0
        for frames in [22, 23, 30] {
            for frame in 1...frames { window.recordFrame(at: time + 0.5 * Double(frame) / Double(frames)) }
            time += 0.5
        }
        XCTAssertEqual(window.samples, [44, 46, 60])
        XCTAssertEqual(window.label, "FPS:50/44/60/1")
    }

    func testANonFiniteTimeAddsNoSample() {
        var window = FrameRateWindow()
        window.recordFrame(at: 0)
        XCTAssertFalse(window.recordFrame(at: .nan))
        XCTAssertFalse(window.recordFrame(at: .infinity))
        XCTAssertTrue(window.samples.isEmpty)
    }
}
#endif
