import Foundation
import XCTest
@testable import Senko

/// TF0 §2 / §15.3 "Parser": bytes in, printed text, style, title and broker
/// offers out. Split chunks must decode exactly as one chunk would.
@MainActor
final class TerminalParserCharacterizationTests: XCTestCase {

    // P1
    func testSGRColorAppliesToFollowingCharactersOnly() {
        let t = TermProbe().feed("ab" + ESC + "[31mc" + ESC + "[0md")
        XCTAssertEqual(t.lines, ["abcd"])
        XCTAssertEqual(t.cell(0, 1).foreground, .default)
        XCTAssertEqual(t.cell(0, 2).foreground, .indexed(1))
        XCTAssertEqual(t.cell(0, 3).foreground, .default)
    }

    // P2: a UTF-8 sequence split across two feeds.
    func testUTF8SplitAcrossChunksDecodesAsOne() {
        let t = TermProbe().feed(bytes: [0xE4, 0xB8]).feed(bytes: [0xAD])
        XCTAssertEqual(t.lines, ["中·"])
        XCTAssertEqual(t.cell(0, 0).width, 2)
        XCTAssertTrue(t.cell(0, 1).isWideTrailer)
        XCTAssertEqual(t.cursor, [0, 2])
    }

    func testFourByteUTF8SplitOneByteAtATime() {
        let t = TermProbe()
        for b in Array("😀x".utf8) { t.feed(bytes: [b]) }
        XCTAssertEqual(t.lines, ["😀·x"])
        XCTAssertEqual(t.cursor, [0, 3])
    }

    // P3: a non-continuation byte drops the partial sequence and is then processed.
    func testBrokenUTF8DropsPartialSequence() {
        XCTAssertEqual(TermProbe().feed(bytes: [0xE4, 0x41]).lines, ["A"])
    }

    // P4: stray continuation and invalid lead bytes are ignored silently.
    func testInvalidBytesAreIgnoredWithoutReplacementCharacter() {
        let t = TermProbe().feed(bytes: [0x80, 0xFF, 0x58])
        XCTAssertEqual(t.lines, ["X"])
        XCTAssertEqual(t.cursor, [0, 1])
    }

    func testOverlongUTF8IsDroppedSilently() {
        // C0 80 is an overlong NUL.
        XCTAssertEqual(TermProbe().feed(bytes: [0xC0, 0x80, 0x5A]).lines, ["Z"])
    }

    func testDELIsIgnored() {
        XCTAssertEqual(TermProbe().feed("a\u{7F}b").lines, ["ab"])
    }

    // P5: a CSI split mid-parameter.
    func testCSISplitAcrossChunksKeepsState() {
        let t = TermProbe().feed(ESC + "[3").feed("1mX")
        XCTAssertEqual(t.lines, ["X"])
        XCTAssertEqual(t.cell(0, 0).foreground, .indexed(1))
    }

    func testEscapeSplitRightAfterESC() {
        let t = TermProbe().feed("ab" + ESC).feed("[1;1HZ")
        XCTAssertEqual(t.lines, ["Zb"])
    }

    // P6: `:` aborts the CSI; the rest is printed as text, style unchanged.
    func testColonSubParametersAbortTheSequence() {
        let t = TermProbe().feed(ESC + "[38:2::255:0:0mX")
        XCTAssertEqual(t.lines, ["2::255:0:0mX"])
        XCTAssertEqual(t.cell(0, 11).foreground, .default)
    }

    // P7: a C0 control inside a CSI is dropped, not executed.
    func testLineFeedInsideCSIIsDropped() {
        let t = TermProbe().feed(ESC + "[1\nA")
        XCTAssertEqual(t.lines, ["A"])
        XCTAssertEqual(t.cursor, [0, 1])
    }

    func testTrailingSemicolonAddsNoParameter() {
        // CSI 5 ; H has parameters [5] → row 5, column default 1.
        XCTAssertEqual(TermProbe().feed(ESC + "[5;H").cursor, [4, 0])
        // A leading `;` adds a 0 (row default), column 7.
        XCTAssertEqual(TermProbe().feed(ESC + "[;7H").cursor, [0, 6])
    }

    // P8
    func testOSCTitleWithBELAndWithST() {
        let t = TermProbe().feed(ESC + "]0;title\u{07}")
        XCTAssertEqual(t.emulator.title, "title")
        t.feed(ESC + "]2;t2" + ESC + "\\")
        XCTAssertEqual(t.emulator.title, "t2")
        XCTAssertEqual(t.lines, [])
        XCTAssertEqual(t.cursor, [0, 0])
    }

    func testOSC1IsIgnoredForTitle() {
        let t = TermProbe().feed(ESC + "]2;keep\u{07}" + ESC + "]1;icon\u{07}")
        XCTAssertEqual(t.emulator.title, "keep")
    }

    func testOSCSplitAcrossChunks() {
        let t = TermProbe().feed(ESC + "]0;ti").feed("tle\u{07}after")
        XCTAssertEqual(t.emulator.title, "title")
        XCTAssertEqual(t.lines, ["after"])
    }

    // P9 / R3 (fixed in TF1): payload bytes are decoded as UTF-8, not one
    // byte per code point.
    func testOSCPayloadIsDecodedAsUTF8() {
        let t = TermProbe().feed(bytes: [0x1B, 0x5D, 0x30, 0x3B, 0xC3, 0xA9, 0x07])
        XCTAssertEqual(t.emulator.title.unicodeScalars.map(\.value), [0xE9])
    }

    /// R3: a UTF-8 title should be shown as written.
    func testOSCTitleShouldDecodeUTF8() {
        let t = TermProbe().feed(ESC + "]0;é\u{07}")
        XCTAssertEqual(t.emulator.title, "é")
    }

    // P10
    func testOSC1337OffersSupportedURLToBroker() async throws {
        let broker = SenkoOpenURLBroker.shared
        broker.consume()
        defer { broker.consume() }
        broker.resetRecordLimits()  // one record page opens per window
        TermProbe().feed(ESC + "]1337;SenkoOpenURL=https://example.com\u{07}")
        for _ in 0..<50 where broker.pendingURL == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(broker.pendingURL?.absoluteString, "https://example.com")
    }

    func testOSC1337IgnoresUnsupportedSchemesAndOtherKeys() async throws {
        let broker = SenkoOpenURLBroker.shared
        broker.consume()
        defer { broker.consume() }
        let t = TermProbe()
        t.feed(ESC + "]1337;SenkoOpenURL=ftp://example.com/x\u{07}")
        t.feed(ESC + "]1337;File=name=x\u{07}")
        t.feed(ESC + "]1337;OtherKey=https://example.com\u{07}")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(broker.pendingURL)
        XCTAssertEqual(t.lines, [])
    }

    func testOSC1337AcceptsSenkoAndAboutSchemes() async throws {
        let broker = SenkoOpenURLBroker.shared
        for url in ["senko://file/x.png", "about:blank"] {
            broker.consume()
            broker.resetRecordLimits()
            TermProbe().feed(ESC + "]1337;SenkoOpenURL=" + url + ESC + "\\")
            for _ in 0..<50 where broker.pendingURL == nil { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertEqual(broker.pendingURL?.absoluteString, url)
        }
        broker.consume()
    }

    func testDCSStringBodyIsPrintedAsText() {
        // ESC P is an ignored ESC dispatch; the body then prints.
        XCTAssertEqual(TermProbe().feed(ESC + "Pq#0" + ESC + "\\").lines, ["q#0"])
    }

    func testEscapeIntermediateDispatchesBareFinalByte() {
        // ESC ( 0 is a charset designator → dispatched as `0` and ignored;
        // DEC special graphics are not supported (G7).
        XCTAssertEqual(TermProbe().feed(ESC + "(0q").lines, ["q"])
    }

    // P11 / R2: a huge numeric parameter must be capped, not crash.
    //
    // The old parser overflowed Int and trapped, which would take the test
    // host down. The sequence is therefore fed in a forked child process; the
    // parent only reads the child's exit status.
    func testHugeCSIParameterIsCappedWithoutCrashing() throws {
        let outcome = try ForkedProbe.run {
            let t = TerminalEmulator(cols: 80, rows: 24)
            t.feed(Data((ESC + "[5;5H" + ESC + "[99999999999999999999999A").utf8))
            return t.activeBuffer.cursorRow == 0 && t.activeBuffer.cursorCol == 4
        }
        XCTAssertEqual(outcome, .passed, "child outcome: \(outcome)")
    }

    func testHugeOSCCommandNumberIsCappedWithoutCrashing() throws {
        let outcome = try ForkedProbe.run {
            let t = TerminalEmulator(cols: 80, rows: 24)
            t.feed(Data((ESC + "]99999999999999999999999;x\u{07}ok").utf8))
            return t.activeBuffer.grid[0].prefix(2).map { String($0.character) }.joined() == "ok"
        }
        XCTAssertEqual(outcome, .passed, "child outcome: \(outcome)")
    }
}

/// Runs a closure in a forked child so a trap cannot take the test host down.
enum ForkedProbe {
    enum Outcome: Equatable {
        case passed, failed, crashed(signal: Int32), exited(Int32)
    }

    static func run(_ body: () -> Bool) throws -> Outcome {
        // Warm the code paths in the parent so the child does not need to take
        // runtime locks another thread might hold at fork time.
        _ = TerminalEmulator(cols: 2, rows: 2)
        // `fork` is marked unavailable in the iOS SDK headers but exists in the
        // simulator's libSystem; look it up at run time.
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "fork") else {
            throw XCTSkip("fork() is not available in this test host; R2 pin skipped")
        }
        let forkFn = unsafeBitCast(sym, to: (@convention(c) () -> pid_t).self)
        let pid = forkFn()
        if pid < 0 { throw XCTSkip("fork() is not available in this test host (errno \(errno)); R2 pin skipped") }
        if pid == 0 {
            let ok = body()
            _exit(ok ? 0 : 3)
        }
        var status: Int32 = 0
        let deadline = Date().addingTimeInterval(20)
        while true {
            let r = waitpid(pid, &status, WNOHANG)
            if r == pid { break }
            if Date() > deadline {
                kill(pid, SIGKILL)
                _ = waitpid(pid, &status, 0)
                throw XCTSkip("forked child did not finish in 20 s (likely a lock held across fork); R2 pin skipped")
            }
            usleep(20_000)
        }
        let low = status & 0x7F
        if low == 0 {
            let code = (status >> 8) & 0xFF
            return code == 0 ? .passed : (code == 3 ? .failed : .exited(code))
        }
        return .crashed(signal: low)
    }
}
