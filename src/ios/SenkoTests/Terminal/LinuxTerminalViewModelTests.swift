import XCTest
@testable import Senko

/// TF2 terminal screen model: start-up, request ownership (T1), the bytes
/// sent after start (T2), failures, resize, clear, keyboard focus and links.
@MainActor
final class LinuxTerminalViewModelTests: XCTestCase {

    /// A runtime with `SandboxKernel`'s request rules: each prepare supersedes
    /// the previous request; stop with a stale request does nothing.
    final class FakeRuntime: @unchecked Sendable {
        private let lock = NSLock()
        private var generation: UInt64 = 0
        private var _sent: [Data] = []
        private var _stops: [UInt64] = []
        private var _sizes: [[Int32]] = []
        private var _started: [String?] = []
        var bootFailure: String?
        var startError: Error?
        var environmentSnapshots = 0
        var didStartCalls = 0
        var output: (@Sendable (Data) -> Void)?
        /// Runs inside `start`, before it returns (to simulate a newer screen).
        var duringStart: (@Sendable () -> Void)?
        /// While set, boot waits here until `finishBoot`.
        var holdsBoot = false
        private var bootWaiters: [CheckedContinuation<Void, Never>] = []
        private(set) var bootsWaiting = 0

        func waitForBoot() async {
            guard holdsBoot else { return }
            bootsWaiting += 1
            await withCheckedContinuation { bootWaiters.append($0) }
        }

        func finishBoot() {
            holdsBoot = false
            bootWaiters.forEach { $0.resume() }
            bootWaiters = []
        }

        var sent: [String] { lock.withLock { _sent.map { String(decoding: $0, as: UTF8.self) } } }
        var stops: [UInt64] { lock.withLock { _stops } }
        var sizes: [[Int32]] { lock.withLock { _sizes } }
        var started: [String?] { lock.withLock { _started } }
        var current: UInt64 { lock.withLock { generation } }

        func prepare() -> UInt64 { lock.withLock { generation += 1; return generation } }

        var runtime: TerminalRuntime {
            TerminalRuntime(
                prepare: { self.prepare() },
                isActive: { request in self.lock.withLock { self.generation == request } },
                setOutput: { output, _ in self.lock.withLock { self.output = output } },
                snapshotEnvironment: { self.lock.withLock { self.environmentSnapshots += 1 } },
                ensureBooted: {
                    await self.waitForBoot()
                    return self.bootFailure
                },
                start: { sessionID, request in
                    self.duringStart?()
                    if let error = self.startError { throw error }
                    try self.lock.withLock {
                        guard self.generation == request else { throw CancellationError() }
                        self._started.append(sessionID)
                    }
                },
                stop: { request in
                    self.lock.withLock {
                        guard self.generation == request else { return }
                        self.generation += 1
                        self._stops.append(request)
                    }
                },
                send: { data in self.lock.withLock { self._sent.append(data) } },
                setSize: { c, r in self.lock.withLock { self._sizes.append([c, r]) } },
                didStart: { self.didStartCalls += 1 })
        }
    }

    private func screenText(_ model: LinuxTerminalViewModel) -> String {
        model.emulator.activeBuffer.grid.map(TerminalTextStyler.text(of:))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    // The real kernel delivers output from a worker thread, and the relay
    // calls back into the screen's closures there.
    func testOutputFromAWorkerThreadReachesTheScreen() async {
        let fake = FakeRuntime()
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime)
        await model.start()
        let output = fake.output
        let done = expectation(description: "appended off the main thread")
        Thread.detachNewThread {
            output?(Data("from a worker\r\n".utf8))
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 5)
        for _ in 0..<200 where !screenText(model).contains("from a worker") {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(screenText(model), "from a worker")
    }

    // T2
    func testSessionScreenTypesTheInitCommandWithoutRunningIt() async {
        let fake = FakeRuntime()
        let model = LinuxTerminalViewModel(sessionId: "s1", initCommand: "ls", runtime: fake.runtime)
        await model.start()
        XCTAssertEqual(fake.started, ["s1"])
        XCTAssertEqual(fake.sent, ["cd /var/senko && clear\n", "ls"])
        XCTAssertEqual(fake.environmentSnapshots, 1)
        XCTAssertEqual(fake.didStartCalls, 1)
        XCTAssertTrue(model.hasStarted)
    }

    func testScreenWithoutSessionSendsOnlyTheInitCommand() async {
        let fake = FakeRuntime()
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: "", runtime: fake.runtime)
        await model.start()
        XCTAssertEqual(fake.started, [nil])
        XCTAssertEqual(fake.sent, [])
    }

    // T1
    func testClosingAnOlderScreenNeverStopsTheNewerShell() async {
        let fake = FakeRuntime()
        var first: LinuxTerminalViewModel? = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime)
        await first?.start()
        let second = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime)
        await second.start()
        let secondRequest = fake.current
        first = nil
        XCTAssertEqual(fake.stops, [], "the first screen's request is stale")
        XCTAssertEqual(fake.current, secondRequest)
        _ = second
    }

    func testClosingTheCurrentScreenStopsItsShell() async {
        let fake = FakeRuntime()
        var model: LinuxTerminalViewModel? = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime)
        await model?.start()
        let request = fake.current
        model = nil
        XCTAssertEqual(fake.stops, [request])
    }

    func testReplacedDuringStartStopsSilently() async {
        let fake = FakeRuntime()
        fake.duringStart = { _ = fake.prepare() }
        let model = LinuxTerminalViewModel(sessionId: "s", initCommand: "ls", runtime: fake.runtime)
        await model.start()
        XCTAssertEqual(fake.sent, [])
        XCTAssertEqual(screenText(model), "", "no failure message for a superseded start")
        XCTAssertFalse(model.hasStarted)
    }

    private nonisolated static func block(on semaphore: DispatchSemaphore) { semaphore.wait() }

    private func settle(_ condition: @autoclosure () -> Bool = false) async {
        for _ in 0..<40 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // Behaviour change: closing a screen during boot ends its start-up.
    func testClosingDuringBootLaunchesNothingAndSendsNothing() async {
        let fake = FakeRuntime()
        fake.holdsBoot = true
        let model = LinuxTerminalViewModel(sessionId: "s", initCommand: "ls", runtime: fake.runtime)
        model.startIfNeeded()
        let request = fake.current
        await settle(fake.bootsWaiting == 1)
        XCTAssertEqual(fake.bootsWaiting, 1)
        model.cancelStartup()
        XCTAssertEqual(fake.stops, [request])
        fake.finishBoot()
        await settle()
        XCTAssertEqual(fake.started, [])
        XCTAssertEqual(fake.sent, [])
        XCTAssertEqual(fake.didStartCalls, 0)
        XCTAssertFalse(model.hasStarted)
        XCTAssertEqual(screenText(model), "")
    }

    func testAScreenClosedDuringBootFailureShowsNothing() async {
        let fake = FakeRuntime()
        fake.holdsBoot = true
        fake.bootFailure = "disk full"
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime)
        model.startIfNeeded()
        await settle(fake.bootsWaiting == 1)
        model.cancelStartup()
        fake.finishBoot()
        await settle()
        XCTAssertEqual(screenText(model), "")
    }

    func testBootDoesNotKeepAClosedScreenAlive() async {
        let fake = FakeRuntime()
        fake.holdsBoot = true
        var model: LinuxTerminalViewModel? = LinuxTerminalViewModel(sessionId: "s", initCommand: "ls", runtime: fake.runtime)
        weak var weakModel = model
        model?.startIfNeeded()
        let request = fake.current
        await settle(fake.bootsWaiting == 1)
        model = nil
        await settle(weakModel == nil)
        XCTAssertNil(weakModel, "start-up holds the screen only weakly")
        XCTAssertEqual(fake.stops, [request])
        fake.finishBoot()
        await settle()
        XCTAssertEqual(fake.started, [])
        XCTAssertEqual(fake.sent, [])
    }

    func testClosingWhileTheShellLaunchesSendsNothing() async {
        let fake = FakeRuntime()
        let entered = DispatchSemaphore(value: 0), proceed = DispatchSemaphore(value: 0)
        fake.duringStart = {
            entered.signal()
            proceed.wait()
        }
        let model = LinuxTerminalViewModel(sessionId: "s", initCommand: "ls", runtime: fake.runtime)
        model.startIfNeeded()
        await Task.detached { Self.block(on: entered) }.value
        model.cancelStartup()
        proceed.signal()
        await settle()
        XCTAssertEqual(fake.started, [], "the stopped request is refused")
        XCTAssertEqual(fake.sent, [])
        XCTAssertEqual(fake.didStartCalls, 0)
        XCTAssertFalse(model.hasStarted)
    }

    func testReappearingAfterACancelledStartStartsOver() async {
        let fake = FakeRuntime()
        fake.holdsBoot = true
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: "ls", runtime: fake.runtime)
        model.startIfNeeded()
        await settle(fake.bootsWaiting == 1)
        model.cancelStartup()
        fake.finishBoot()
        await settle()
        await model.start()
        XCTAssertTrue(model.hasStarted)
        XCTAssertEqual(fake.started, [nil])
        XCTAssertEqual(fake.sent, ["ls"], "the first start-up left nothing behind")
    }

    func testARunningShellOutlivesADisappearance() async {
        let fake = FakeRuntime()
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime)
        await model.start()
        model.cancelStartup()
        XCTAssertEqual(fake.stops, [], "only releasing the screen stops a running shell")
        XCTAssertTrue(model.hasStarted)
    }

    func testBootFailureIsPrintedOnScreenAndCanBeRetried() async {
        let fake = FakeRuntime()
        fake.bootFailure = "disk full"
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: "ls", runtime: fake.runtime)
        await model.start()
        XCTAssertTrue(screenText(model).contains("disk full"))
        XCTAssertEqual(model.emulator.activeBuffer.cursorRow, 1, "the message ends with CR LF")
        XCTAssertEqual(model.emulator.activeBuffer.cursorCol, 0)
        XCTAssertEqual(fake.sent, [], "the message is not sent to the shell")
        XCTAssertFalse(model.hasStarted)
        fake.bootFailure = nil
        await model.start()
        XCTAssertTrue(model.hasStarted)
        XCTAssertEqual(fake.sent, ["ls"])
    }

    func testStartFailureIsPrintedOnScreen() async {
        struct Failure: LocalizedError { var errorDescription: String? { "no shell" } }
        let fake = FakeRuntime()
        fake.startError = Failure()
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime)
        await model.start()
        XCTAssertTrue(screenText(model).contains("no shell"))
        XCTAssertFalse(model.hasStarted)
    }

    func testDeviceRepliesAndOutputGoThroughTheRuntime() async throws {
        let fake = FakeRuntime()
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime)
        await model.start()
        let output = try XCTUnwrap(fake.output)
        output(Data("hi\u{1B}[6n".utf8))
        for _ in 0..<100 where screenText(model).isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(screenText(model), "hi")
        XCTAssertEqual(fake.sent, ["\u{1B}[1;3R"])
    }

    func testResizeReportsTheEmulatorsClampedSize() {
        let fake = FakeRuntime()
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime)
        model.resize(cols: 100, rows: 30)
        model.resize(cols: 5000, rows: 5000)
        XCTAssertEqual(fake.sizes, [[100, 30], [Int32(TerminalEmulator.maxColumns), Int32(TerminalEmulator.maxRows)]])
        XCTAssertEqual(model.emulator.cols, TerminalEmulator.maxColumns)
    }

    func testClearScreenSendsClearAndEmptiesScrollback() {
        let fake = FakeRuntime()
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime,
                                           emulator: TerminalEmulator(cols: 10, rows: 3))
        model.emulator.feed(Data((0..<20).map { "\($0)\r\n" }.joined().utf8))
        XCTAssertFalse(model.emulator.activeBuffer.scrollback.isEmpty)
        let version = model.emulator.version
        model.clearScreen()
        XCTAssertEqual(fake.sent, ["clear\n"])
        XCTAssertTrue(model.emulator.activeBuffer.scrollback.isEmpty)
        XCTAssertGreaterThan(model.emulator.version, version, "the renderer is told to redraw")
    }

    func testPasteSendsPasteboardTextUnchanged() {
        let fake = FakeRuntime()
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: fake.runtime)
        let saved = UIPasteboard.general.string
        defer { UIPasteboard.general.string = saved ?? "" }
        UIPasteboard.general.string = "a\nb"
        model.pastePasteboard()
        UIPasteboard.general.string = ""
        model.pastePasteboard()
        XCTAssertEqual(fake.sent, ["a b"], "no paste brackets: the line break is a space")
    }

    // MARK: Keyboard focus (§7.3)

    func testKeyboardToggleRules() {
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: FakeRuntime().runtime)
        XCTAssertTrue(model.keyboardActive, "starts active")
        model.keyboardWillShow()
        model.toggleKeyboard()
        XCTAssertFalse(model.keyboardActive, "visible keyboard → deactivate")
        model.keyboardWillHide()
        XCTAssertFalse(model.keyboardActive)
        model.toggleKeyboard()
        XCTAssertTrue(model.keyboardActive, "inactive → activate")
        // Active with no software keyboard (hardware keyboard): bounce.
        model.toggleKeyboard()
        XCTAssertFalse(model.keyboardActive)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(model.keyboardActive, "re-activated on the next turn")
    }

    func testKeyboardHideDoesNotDeactivateAndSheetsBlockFocus() {
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: FakeRuntime().runtime)
        model.keyboardWillShow()
        model.keyboardWillHide()
        XCTAssertTrue(model.keyboardActive, "a hardware keyboard keeps working")
        XCTAssertFalse(model.softwareKeyboardVisible)
        model.activeSheet = .files
        XCTAssertFalse(model.wantsKeyboardFocus)
        model.keyboardActive = false
        model.keyboardWillShow()
        XCTAssertFalse(model.keyboardActive, "a keyboard for a sheet does not activate the terminal")
        model.appDidBecomeActive()
        XCTAssertFalse(model.keyboardActive)
        model.activeSheet = nil
        let request = model.focusRequest
        model.appDidBecomeActive()
        XCTAssertTrue(model.keyboardActive)
        XCTAssertTrue(model.wantsKeyboardFocus)
        XCTAssertEqual(model.focusRequest, request + 1)
    }

    // MARK: Links (§7.5)

    func testOfferedURLs() throws {
        let model = LinuxTerminalViewModel(sessionId: nil, initCommand: nil, runtime: FakeRuntime().runtime)
        let broker = SenkoOpenURLBroker.shared
        let web = try XCTUnwrap(URL(string: "https://example.com"))
        broker.offer(web)
        model.handleOfferedURL(broker.pendingOffer)
        XCTAssertEqual(model.activeSheet, .link(web, recordScope: nil))
        XCTAssertNil(broker.pendingURL, "consumed")
        model.handleOfferedURL(.init(url: web, recordScope: "terminal:made-up"))
        XCTAssertEqual(model.activeSheet, .link(web, recordScope: "terminal:made-up"), "a record's page opens apart from the browser's data")
        let shown = try XCTUnwrap(model.activeSheet?.previewView())
        XCTAssertTrue(shown.privateData, "the terminal's sheet shows it as a private page")
        XCTAssertEqual(shown.recordScope, "terminal:made-up")
        XCTAssertEqual(LinuxTerminalViewModel.Sheet.link(web).previewView()?.privateData, false, "a tapped link keeps the browser's data")
        let senko = try XCTUnwrap(URL(string: "senko://file/x"))
        model.activeSheet = nil
        broker.offer(senko)
        model.handleOfferedURL(broker.pendingOffer)
        XCTAssertNil(model.activeSheet, "only web links open here")
        XCTAssertNil(broker.pendingURL, "every offer is consumed")
        model.handleOfferedURL(nil)
        XCTAssertNil(model.activeSheet)
    }
}
