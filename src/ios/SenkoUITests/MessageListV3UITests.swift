import XCTest

/// Scrolling and streaming checks for the UIKit transcript (`CollectionViewMessageListV3`).
///
/// Each test launches the Debug-only message-list harness (`--uitest-message-list`), which
/// replays a canned session from the app's bundled test data, then flings the list at several
/// speeds while recording screenshots. Every test ends with an average frame-rate gate read from
/// the harness's `fpsData` probe; in instant mode it also checks that the visible rows stay put
/// once a scroll settles. Screenshot spikes are reported and attached, never asserted.
@MainActor
final class MessageListV3UITests: XCTestCase {
    private enum Replay: String {
        case instant
        case stream
    }

    private struct Speed {
        let name: String
        let velocity: XCUIGestureVelocity
    }

    private static let fourSpeeds = [
        Speed(name: "fast", velocity: .fast),
        Speed(name: "veryFast", velocity: XCUIGestureVelocity(3500)),
        Speed(name: "extreme", velocity: XCUIGestureVelocity(5000)),
        Speed(name: "max", velocity: XCUIGestureVelocity(8000)),
    ]
    private static let maxSpeed = XCUIGestureVelocity(8000)
    private static let minimumAverageFPS = 25

    private var app: XCUIApplication!
    private var replay: Replay = .instant
    private var caseNumber = 0
    private var step = 0
    private var action = 0

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }


    // MARK: - Tests

    func testLongContentAndMessageGroupsRender() {
        launch(scenario: "mixed", replay: .instant, caseNumber: 1)
        pause(step: 1, "rendered")
        XCTAssertTrue(transcript.exists)
        XCTAssertGreaterThan(transcript.cells.count, 0)

        var seen = SeenRows()
        seen.update(from: app)
        transcript.swipeDown()
        transcript.swipeDown()
        Thread.sleep(forTimeInterval: 1)

        for (from, to) in [(0.9, 0.1), (0.1, 0.9)] {
            for speed in Self.fourSpeeds {
                flingAndCheck(from: from, to: to, velocity: speed.velocity, context: "mixed \(from)->\(to) \(speed.name)")
                seen.update(from: app)
                XCTAssertGreaterThan(transcript.cells.count, 0)
            }
        }
        flingBackAndForth(rounds: 4, context: "mixed")

        seen.update(from: app)
        XCTAssertGreaterThanOrEqual(seen.assistantHeaders.count, 2, "Expected at least two assistant groups, saw \(seen.assistantHeaders)")
        XCTAssertTrue(seen.userMessage, "No user message row was ever on screen")
        XCTAssertTrue(seen.assistantText, "No assistant text block was ever on screen")
        XCTAssertTrue(transcript.exists)
        XCTAssertGreaterThan(transcript.cells.count, 0)
    }

    func testFiftyMessagesScrollAndLoadLazily() {
        runInstantScrollPass(scenario: "manyMessages", caseNumber: 2, swipesToTop: 2, roundTrips: 5)
    }

    func testStreamingFollowsTheBottom() {
        launch(scenario: "mixed", replay: .stream, caseNumber: 3)
        XCTAssertTrue(transcript.exists)

        for round in 1...4 {
            checkScrollHealth(captureStill(for: 3), context: "streaming still \(round)")
            if transcript.exists { XCTAssertGreaterThan(transcript.cells.count, 0) }
        }

        // The list should be pinned to the newest content: no instantiated row may end far
        // below the bottom of the list.
        if transcript.exists, let lowestRowBottom = cellFrames(in: transcript).values.map(\.maxY).max() {
            let gap = abs(transcript.frame.maxY - lowestRowBottom)
            XCTAssertLessThan(gap, 300, "Lowest row ends \(gap) pt from the bottom of the list")
        }

        pause(step: 2, "waiting for the replay to finish")
        XCTAssertTrue(waitForReplayFinished(timeout: 40), "Streaming replay did not finish")
        XCTAssertGreaterThan(transcript.cells.count, 0)
    }

    func testFlingingWhileStreamingThenHovering() {
        launch(scenario: "mixed", replay: .stream, caseNumber: 4)
        XCTAssertTrue(transcript.exists)
        pause(step: 1, "let content stream")
        XCTAssertGreaterThan(transcript.cells.count, 0)

        for speed in Self.fourSpeeds {
            flingAndCheck(from: 0.1, to: 0.9, velocity: speed.velocity, context: "streaming up \(speed.name)")
            checkScrollHealth(captureStill(for: 2), context: "hover after \(speed.name)")
        }
        flingBackAndForth(rounds: 2, context: "streaming")

        let scrollToBottom = app.buttons["scrollToBottomButton"]
        if scrollToBottom.exists, scrollToBottom.isHittable {
            scrollToBottom.tap()
        }

        pause(step: 2, "waiting for the replay to finish")
        XCTAssertTrue(waitForReplayFinished(timeout: 45), "Streaming replay did not finish")
        XCTAssertGreaterThan(transcript.cells.count, 0)
    }

    func testTravelPlanningScrollStability() {
        runInstantScrollPass(scenario: "travelPlanning", caseNumber: 5, swipesToTop: 3, roundTrips: 5)
    }

    func testHealthDataScrollStabilityWithFrameRateGate() {
        runInstantScrollPass(
            scenario: "healthData", caseNumber: 6, swipesToTop: 3, roundTrips: 5, gateEachFling: true
        )
    }

    func testTravelPlanningWhileStreaming() {
        launch(scenario: "travelPlanning", replay: .stream, caseNumber: 7)
        XCTAssertTrue(transcript.exists)

        for round in 1...6 {
            checkScrollHealth(captureStill(for: 3), context: "travel streaming still \(round)")
            if transcript.exists { XCTAssertGreaterThan(transcript.cells.count, 0) }
        }

        let threeSpeeds = Self.fourSpeeds.filter { $0.name != "veryFast" }
        for speed in threeSpeeds {
            flingAndCheck(from: 0.05, to: 0.95, velocity: speed.velocity, context: "travel streaming up \(speed.name)")
            checkScrollHealth(captureStill(for: 2), context: "travel hover after \(speed.name)")
        }
        flingBackAndForth(rounds: 2, context: "travel streaming")

        pause(step: 2, "waiting for the replay to finish")
        XCTAssertTrue(waitForReplayFinished(timeout: 60), "Streaming replay did not finish")
        XCTAssertGreaterThan(transcript.cells.count, 0)
    }

    // MARK: - Shared scroll pass

    /// Launch instantly, climb toward the top, fling down then up at every speed, then
    /// alternate full-speed flings.
    private func runInstantScrollPass(
        scenario: String, caseNumber: Int, swipesToTop: Int, roundTrips: Int, gateEachFling: Bool = false
    ) {
        launch(scenario: scenario, replay: .instant, caseNumber: caseNumber)
        pause(step: 1, "rendered")
        XCTAssertTrue(transcript.exists)
        XCTAssertGreaterThan(transcript.cells.count, 0)

        for _ in 0..<swipesToTop { transcript.swipeDown() }
        Thread.sleep(forTimeInterval: 1)

        for (from, to) in [(0.95, 0.05), (0.05, 0.95)] {
            for speed in Self.fourSpeeds {
                let context = "\(scenario) \(from)->\(to) \(speed.name)"
                flingAndCheck(from: from, to: to, velocity: speed.velocity, context: context)
                if gateEachFling { assertFrameRate(context: context) }
                XCTAssertGreaterThan(transcript.cells.count, 0)
            }
        }
        flingBackAndForth(rounds: roundTrips, context: scenario)
        if gateEachFling { assertFrameRate(context: "\(scenario) full-speed round trips") }

        XCTAssertTrue(transcript.exists)
    }

    /// Full-speed flings toward later messages and back, two seconds of capture each.
    private func flingBackAndForth(rounds: Int, context: String) {
        for round in 1...rounds {
            flingAndCheck(from: 0.95, to: 0.05, velocity: Self.maxSpeed, captureFor: 2, context: "\(context) round \(round) down")
            flingAndCheck(from: 0.05, to: 0.95, velocity: Self.maxSpeed, captureFor: 2, context: "\(context) round \(round) up")
        }
    }

    // MARK: - Launch and waits

    private var transcript: XCUIElement { app.collectionViews.firstMatch }

    private func launch(scenario: String, replay: Replay, caseNumber: Int, file: StaticString = #filePath, line: UInt = #line) {
        self.caseNumber = caseNumber
        self.replay = replay
        step = 0
        action = 0

        let app = XCUIApplication()
        app.launchArguments.append("--uitest-message-list")
        app.launchEnvironment["UITEST_MODE"] = replay.rawValue
        app.launchEnvironment["UITEST_SCENARIO"] = scenario
        app.launch()
        self.app = app
        // Every case ends with a frame-rate gate over the whole run.
        addTeardownBlock { @MainActor [weak self] in
            guard let self, let app = self.app, app.collectionViews.firstMatch.exists else { return }
            self.assertFrameRate(context: "after case \(self.caseNumber)")
        }

        XCTAssertTrue(
            app.otherElements["messageListTestView"].waitForExistence(timeout: 10),
            "Message list harness did not appear", file: file, line: line
        )
        XCTAssertTrue(waitForCells(), "Transcript showed no rows", file: file, line: line)
    }

    private func waitForCells(atLeast minimum: Int = 1, timeout: TimeInterval = 10) -> Bool {
        let hasRows = { self.transcript.exists && self.transcript.cells.count >= minimum }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !hasRows() {
            Thread.sleep(forTimeInterval: 0.25)
        }
        return hasRows()
    }

    /// The probe's value turns `finished` once the last block has streamed. Row counts can't
    /// tell, because the list only keeps the rows near the screen.
    private func waitForReplayFinished(timeout: TimeInterval) -> Bool {
        let finished = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "finished"),
            object: app.staticTexts["fpsData"]
        )
        return XCTWaiter().wait(for: [finished], timeout: timeout) == .completed
    }

    /// A three-second pause between phases; it also gives a streaming replay time to produce text.
    private func pause(step newStep: Int? = nil, _ note: String) {
        if let newStep {
            step = newStep
            action = 0
        }
        action += 1
        print("[MessageListV3] case \(caseNumber) step \(step) action \(action): \(note)")
        Thread.sleep(forTimeInterval: 3)
    }

    // MARK: - Frame rate

    private struct FrameRate {
        let average: Int
        let minimum: Int
        let maximum: Int
        let drops: Int

        /// Parses the probe label `FPS:<avg>/<min>/<max>/<drops>`.
        init?(label: String) {
            guard label.hasPrefix("FPS:") else { return nil }
            let parts = label.dropFirst(4).split(separator: "/", omittingEmptySubsequences: false)
            let numbers = parts.compactMap { Int($0) }
            guard parts.count == 4, numbers.count == 4 else { return nil }
            (average, minimum, maximum, drops) = (numbers[0], numbers[1], numbers[2], numbers[3])
        }
    }

    private func readFrameRate() -> FrameRate? {
        let probe = app.staticTexts["fpsData"]
        guard probe.waitForExistence(timeout: 3) else { return nil }
        return FrameRate(label: probe.label)
    }

    private func assertFrameRate(context: String, file: StaticString = #filePath, line: UInt = #line) {
        Thread.sleep(forTimeInterval: 1)
        guard let rate = readFrameRate() else {
            XCTFail("\(context): missing display-link samples", file: file, line: line)
            return
        }
        let rating = rate.minimum >= 30 ? "smooth" : rate.minimum >= 20 ? "uneven" : "choppy"
        print("[MessageListV3] \(context): FPS avg \(rate.average) min \(rate.minimum) (\(rating)) max \(rate.maximum) drops \(rate.drops)")
        XCTAssertGreaterThanOrEqual(
            rate.average, Self.minimumAverageFPS,
            "\(context): average \(rate.average) FPS is under \(Self.minimumAverageFPS)", file: file, line: line
        )
    }

    // MARK: - Gestures and capture

    /// Presses near the left edge so code blocks and tables that scroll sideways don't take the
    /// drag. Moving the finger up (from 0.9 to 0.1) brings later messages into view.
    private func fling(from: CGFloat, to: CGFloat, velocity: XCUIGestureVelocity) {
        let start = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: from))
        let end = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: to))
        start.press(forDuration: 0.01, thenDragTo: end, withVelocity: velocity, thenHoldForDuration: 0)
    }

    /// Screenshots on the calling thread every 0.1 s while nothing is touching the list.
    private func captureStill(for duration: TimeInterval = 2) -> JumpReport {
        var frames: [UIImage] = []
        let end = Date().addingTimeInterval(duration)
        while Date() < end {
            frames.append(XCUIScreen.main.screenshot().image)
            Thread.sleep(forTimeInterval: 0.1)
        }
        return JumpReport(frames: frames)
    }

    /// Flings while a background recorder screenshots the screen, analyses the frames, attaches
    /// the frames around any jump, and runs the scroll health check.
    @discardableResult
    private func flingAndCheck(
        from: CGFloat, to: CGFloat, velocity: XCUIGestureVelocity = .fast, captureFor duration: TimeInterval = 3,
        context: String, file: StaticString = #filePath, line: UInt = #line
    ) -> JumpReport {
        action += 1
        let recorder = ScreenRecorder(screen: XCUIScreen.main)
        recorder.start()
        fling(from: from, to: to, velocity: velocity)
        Thread.sleep(forTimeInterval: duration + 1)
        let lateDeadline = Date().addingTimeInterval(10)
        while recorder.frameCount < 3, Date() < lateDeadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        let frames = recorder.stop()

        let report = JumpReport(frames: frames)
        if !report.isStable {
            for index in report.framesAroundSpikes(limit: 8) {
                let attachment = XCTAttachment(image: frames[index])
                attachment.name = "\(context) frame \(index)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
        checkScrollHealth(report, context: context, file: file, line: line)
        return report
    }

    // MARK: - Scroll health

    private func checkScrollHealth(_ report: JumpReport, context: String, file: StaticString = #filePath, line: UInt = #line) {
        print("[MessageListV3] \(context): \(report.summary)")
        XCTAssertGreaterThanOrEqual(report.frameCount, 3, "\(context): missing capture samples", file: file, line: line)

        guard let rate = readFrameRate() else {
            XCTFail("\(context): missing display-link samples", file: file, line: line)
            return
        }
        print("[MessageListV3] \(context): FPS avg \(rate.average)")

        // Streaming rows keep growing, so only a finished transcript must hold still.
        guard replay == .instant else { return }
        let before = cellFrames(in: transcript)
        XCTAssertFalse(before.isEmpty, "\(context): no visible rows", file: file, line: line)
        Thread.sleep(forTimeInterval: 0.35)
        let after = cellFrames(in: transcript)
        XCTAssertEqual(
            Set(before.keys), Set(after.keys), "\(context): visible messages changed after settling", file: file, line: line
        )
        for (identifier, old) in before {
            guard let new = after[identifier] else { continue }
            XCTAssertEqual(new.minY, old.minY, accuracy: 2, "\(context): \(identifier) moved after settling", file: file, line: line)
            XCTAssertEqual(new.height, old.height, accuracy: 2, "\(context): \(identifier) resized after settling", file: file, line: line)
        }
    }

    /// Frames of the rows that overlap the list, keyed by their `messageCell.*` identifier.
    private func cellFrames(in list: XCUIElement) -> [String: CGRect] {
        guard let snapshot = try? list.snapshot() else { return [:] }
        let bounds = snapshot.frame
        var frames: [String: CGRect] = [:]
        func collect(_ node: XCUIElementSnapshot) {
            for child in node.children {
                if child.elementType == .cell {
                    if !child.identifier.isEmpty, child.frame.intersects(bounds) {
                        frames[child.identifier] = child.frame
                    }
                } else {
                    collect(child)
                }
            }
        }
        collect(snapshot)
        return frames
    }

    /// Row kinds seen at any point; UIKit only exposes the rows it has built, so it accumulates.
    private struct SeenRows {
        var assistantHeaders: Set<String> = []
        var userMessage = false
        var assistantText = false

        @MainActor
        mutating func update(from app: XCUIApplication) {
            let everything = app.descendants(matching: .any)
            let headers = everything.matching(NSPredicate(format: "identifier BEGINSWITH %@", "assistantHeader."))
            assistantHeaders.formUnion(headers.allElementsBoundByIndex.map(\.identifier))
            if !userMessage { userMessage = everything["userMessage"].exists }
            if !assistantText { assistantText = everything["assistantTextBlock"].exists }
        }
    }
}

// MARK: - Background screen recorder

/// Takes a screenshot every 0.1 s on its own thread, so frames keep coming while the main
/// thread is inside a synchronous drag gesture.
///
/// `XCUIScreen` is main-actor isolated in Swift, so the recorder reaches its `screenshot`
/// method and the screenshot's `image` through Objective-C messaging.
private final class ScreenRecorder: @unchecked Sendable {
    private let screen: NSObject
    private let lock = NSLock()
    private var frames: [UIImage] = []
    private var running = false
    private var thread: Thread?

    init(screen: NSObject) {
        self.screen = screen
    }

    var frameCount: Int {
        lock.withLock { frames.count }
    }

    func start() {
        lock.withLock { running = true }
        let thread = Thread { [self] in
            while lock.withLock({ running }) {
                autoreleasepool {
                    if let image = takeScreenshot() {
                        lock.withLock { frames.append(image) }
                    }
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        self.thread = thread
        thread.start()
    }

    func stop() -> [UIImage] {
        lock.withLock {
            running = false
            return frames
        }
    }

    private func takeScreenshot() -> UIImage? {
        guard let shot = screen.perform(NSSelectorFromString("screenshot"))?.takeUnretainedValue() as? NSObject else {
            return nil
        }
        return shot.value(forKey: "image") as? UIImage
    }
}

// MARK: - Frame comparison

/// Share of pixels (0...1) whose gray level differs by more than 8 between two screenshots,
/// compared at 160 px on the longer side.
private func changedFraction(_ first: UIImage, _ second: UIImage) -> Double? {
    guard let a = grayThumbnail(first), let b = grayThumbnail(second), a.count == b.count, !a.isEmpty else {
        return nil
    }
    let changed = zip(a, b).count { abs(Int($0) - Int($1)) > 8 }
    return Double(changed) / Double(a.count)
}

private func grayThumbnail(_ image: UIImage) -> [UInt8]? {
    guard let source = image.cgImage, source.width > 0, source.height > 0 else { return nil }
    let longer = 160.0
    let scale = longer / Double(max(source.width, source.height))
    let width = max(1, Int((Double(source.width) * scale).rounded()))
    let height = max(1, Int((Double(source.height) * scale).rounded()))
    var pixels = [UInt8](repeating: 0, count: width * height)
    let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(
            data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return false }
        context.interpolationQuality = .low
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    return drawn ? pixels : nil
}

/// Looks for visible jumps in a run of screenshots taken 0.1 s apart. After the biggest change
/// (the fling itself) the screen should calm down steadily; a change that grows again, or a
/// still frame between two moving ones, is reported as a spike. Diagnostic only.
private struct JumpReport {
    struct Spike {
        let frame: Int
        let diff: Double
    }

    let frameCount: Int
    private(set) var spikes: [Spike] = []
    private(set) var peak = 0.0
    private(set) var mean = 0.0

    var isStable: Bool { spikes.isEmpty }

    var summary: String {
        let listed = spikes.map { "#\($0.frame)=\(String(format: "%.3f", $0.diff))" }.joined(separator: ", ")
        return "\(frameCount) frames, \(spikes.count) spikes [\(listed)], peak \(String(format: "%.3f", peak)), mean \(String(format: "%.3f", mean))"
    }

    init(frames: [UIImage]) {
        frameCount = frames.count
        guard frames.count >= 3 else { return }
        let diffs = zip(frames, frames.dropFirst()).compactMap { changedFraction($0, $1) }
        guard diffs.count >= 3, let peakIndex = diffs.indices.max(by: { diffs[$0] < diffs[$1] }) else { return }

        if peakIndex + 2 < diffs.count {
            for index in (peakIndex + 1)..<diffs.count {
                let previous = diffs[index - 1]
                let rise = diffs[index] - previous
                if rise > 0.05, previous > 0.001, rise / previous > 0.5 {
                    spikes.append(Spike(frame: index + 1, diff: diffs[index]))
                }
            }
        }

        var index = max(1, peakIndex)
        while index + 1 < diffs.count {
            if diffs[index - 1] > 0.05, diffs[index] < 0.005, diffs[index + 1] > 0.03 {
                spikes.append(Spike(frame: index + 1, diff: diffs[index]))
            }
            index += 1
        }

        peak = diffs[peakIndex]
        mean = diffs.reduce(0, +) / Double(diffs.count)
    }

    /// Indices of the frames from two before to one after each spike, capped at `limit`.
    func framesAroundSpikes(limit: Int) -> [Int] {
        guard frameCount > 0 else { return [] }
        var indices = Set<Int>()
        for spike in spikes {
            let low = max(0, spike.frame - 2)
            let high = min(frameCount - 1, spike.frame + 1)
            if low <= high { indices.formUnion(low...high) }
        }
        return Array(indices.sorted().prefix(limit))
    }
}
