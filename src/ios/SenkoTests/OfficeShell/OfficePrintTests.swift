import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Print, shared by the three editors: one at a time, and its panel waits for the editor's gate.
@MainActor
final class OfficePrintTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    private static let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200)).pdfData { $0.beginPage() }

    @MainActor @Observable final class Log {
        var ready = false
        @ObservationIgnored var made = 0
        @ObservationIgnored var shown: [String] = []
        @ObservationIgnored var failures: [String] = []
        /// Closes the panel the print is showing.
        @ObservationIgnored var close: (@MainActor @Sendable ((any Error)?) -> Void)?
    }

    private struct Editor: View {
        let log: Log
        let print: OfficePrint

        var body: some View {
            Color.clear.officePrint(print, ready: log.ready, in: { nil }) { log.failures.append($0.message) }
        }
    }

    private func editor(_ log: Log) -> (OfficePrint, UIWindow) {
        let print = OfficePrint()
        print.show = { _, title, _, done in
            log.shown.append(title)
            log.close = done
        }
        return (print, hosting.host(Editor(log: log, print: print), width: 390))
    }

    private func start(_ print: OfficePrint, _ log: Log, title: String = "Doc", data: Data? = OfficePrintTests.pdf) {
        print.start(title: title) {
            log.made += 1
            try? await Task.sleep(for: .milliseconds(50))
            return data
        }
    }

    private func wait(_ window: UIWindow, _ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<100 where !done() {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(done(), what)
    }

    func testASecondTapDoesNothingUntilThePanelHasClosed() async throws {
        let log = Log()
        log.ready = true
        let (print, window) = editor(log)
        start(print, log)
        start(print, log, title: "While it is made")
        try await wait(window, "the panel") { log.shown == ["Doc"] }
        start(print, log, title: "Under the panel")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(log.made, 1)
        log.close?(nil)
        start(print, log, title: "Again")
        try await wait(window, "the next print") { log.shown == ["Doc", "Again"] }
        XCTAssertEqual(log.failures, [])
    }

    func testThePanelWaitsForTheGate() async throws {
        let log = Log()
        let (print, window) = editor(log)
        start(print, log)
        try await wait(window, "the PDF") { print.isWaiting }
        hosting.settle(window, turns: 6)
        XCTAssertEqual(log.shown, [])
        log.ready = true
        try await wait(window, "the panel") { log.shown == ["Doc"] }
        XCTAssertFalse(print.isWaiting, "the gate may shut")
    }

    func testAPrintThatFailsSaysWhyAndLetsTheNextOneGo() async throws {
        let log = Log()
        log.ready = true
        let (print, window) = editor(log)
        start(print, log, data: Data("not a PDF".utf8))
        try await wait(window, "refused") { log.failures.count == 1 }
        XCTAssertEqual(log.shown, [])
        start(print, log, data: nil)
        try await wait(window, "no PDF: its maker says why") { log.made == 2 }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(log.failures.count, 1)
        start(print, log)
        try await wait(window, "the panel") { log.shown == ["Doc"] }
        log.close?(CocoaError(.fileNoSuchFile))
        XCTAssertEqual(log.failures.count, 2)
    }
}
