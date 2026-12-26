import XCTest
@testable import Senko

/// Several kept terminals: each has its own shell, the shell outlives its
/// screen, and what was on screen comes back after a relaunch.
@MainActor
final class TerminalSessionsTests: XCTestCase {
    /// Stands in for the runtime: records what each terminal was asked to do.
    private final class FakeHost: @unchecked Sendable {
        private let lock = NSLock()
        private var running: [String: (output: @Sendable (Data) -> Void, onExit: @Sendable () -> Void)] = [:]
        private(set) var starts: [String] = []
        private(set) var directories: [String: String] = [:]
        private(set) var sent: [String: [Data]] = [:]
        private(set) var stopped: [String] = []
        var bootFailure: String?

        var host: KeptTerminalHost {
            KeptTerminalHost(
                ensureBooted: { [self] in bootFailure },
                start: { [self] id, directory, _, _, output, onExit in
                    lock.withLock {
                        guard running[id] == nil else { return }
                        directories[id] = directory
                        running[id] = (output, onExit); starts.append(id)
                    }
                },
                isAlive: { [self] id in lock.withLock { running[id] != nil } },
                send: { [self] id, data in lock.withLock { sent[id, default: []].append(data) } },
                setSize: { _, _, _ in },
                stop: { [self] id in lock.withLock { running[id] = nil; stopped.append(id) } },
                snapshotEnvironment: {})
        }

        func print(_ text: String, in id: String) {
            lock.withLock { running[id]?.output }?(Data(text.utf8))
        }

        func exit(_ id: String) {
            let handler = lock.withLock { () -> (@Sendable () -> Void)? in
                defer { running[id] = nil }
                return running[id]?.onExit
            }
            handler?()
        }
    }

    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("terminals-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func drain() async {
        // Output reaches the screen through a hop to the main queue.
        for _ in 0..<5 { await Task.yield(); try? await Task.sleep(for: .milliseconds(20)) }
    }

    private func screenText(_ session: TerminalSession) -> String {
        let buffer = session.emulator.activeBuffer
        return (0..<buffer.rows).map { row in
            String(buffer.grid[row].map(\.character)).trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
    }

    // MARK: The list

    func testNewTerminalsGetTheLowestFreeNameAndPersist() {
        let fake = FakeHost()
        let store = TerminalSessions(directory: directory, host: fake.host)
        let first = store.create(), second = store.create(), third = store.create()
        XCTAssertEqual([first.title, second.title, third.title], ["Terminal", "Terminal 2", "Terminal 3"])
        store.delete(second.id)
        XCTAssertEqual(store.create().title, "Terminal 2")

        let reopened = TerminalSessions(directory: directory, host: fake.host)
        XCTAssertEqual(Set(reopened.records.map(\.title)), ["Terminal", "Terminal 2", "Terminal 3"])
    }

    func testAProjectKeepsItsOwnTerminalWhoseShellStartsInItsFolder() async throws {
        let fake = FakeHost()
        let store = TerminalSessions(directory: directory, host: fake.host)
        let plain = store.create()
        let project = store.terminal(forProject: "notes-api", directory: "/var/senko/shared/Code/notes-api")
        XCTAssertEqual(project.title, "notes-api")
        XCTAssertEqual(store.terminal(forProject: "renamed", directory: "/var/senko/shared/Code/notes-api").id, project.id)
        XCTAssertNotEqual(store.terminal(forProject: "other", directory: "/var/senko/shared/Code/other").id, project.id)

        // The folder survives a relaunch and reaches the shell's start; a plain terminal has none.
        let reopened = TerminalSessions(directory: directory, host: fake.host)
        let failure = try await XCTUnwrap(reopened.session(for: project.id)).startIfNeeded()
        let plainFailure = try await XCTUnwrap(reopened.session(for: plain.id)).startIfNeeded()
        XCTAssertNil(failure); XCTAssertNil(plainFailure)
        XCTAssertEqual(fake.directories, [project.id: "/var/senko/shared/Code/notes-api"])
    }

    func testRenameKeepsANonEmptyNameAndTheListPutsTheLastUsedFirst() {
        let store = TerminalSessions(directory: directory, host: FakeHost().host)
        let old = store.create(now: Date(timeIntervalSince1970: 100))
        let new = store.create(now: Date(timeIntervalSince1970: 200))
        store.rename(old.id, to: "  Build server  ")
        store.rename(new.id, to: "   ")
        XCTAssertEqual(store.title(of: old.id), "Build server")
        XCTAssertEqual(store.title(of: new.id), "Terminal 2")
        XCTAssertEqual(store.sorted.map(\.id), [new.id, old.id])
        store.markUsed(old.id, now: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(store.sorted.map(\.id), [old.id, new.id])
    }

    func testHomeOpensTheLastUsedTerminalOrMakesTheFirst() {
        let store = TerminalSessions(directory: directory, host: FakeHost().host)
        let made = store.mostRecent()
        XCTAssertEqual(store.records, [made])
        let later = store.create(now: Date().addingTimeInterval(60))
        XCTAssertEqual(store.mostRecent().id, later.id)
    }

    // MARK: Shells

    func testEachTerminalHasItsOwnShellAndKeepsItWhenTheScreenCloses() async throws {
        let fake = FakeHost()
        let store = TerminalSessions(directory: directory, host: fake.host)
        let a = store.create(), b = store.create()
        let first = try XCTUnwrap(store.session(for: a.id)), second = try XCTUnwrap(store.session(for: b.id))
        let firstFailure = await first.startIfNeeded()
        let secondFailure = await second.startIfNeeded()
        XCTAssertNil(firstFailure); XCTAssertNil(secondFailure)
        XCTAssertEqual(Set(fake.starts), [a.id, b.id])

        fake.print("alpha\r\n", in: a.id)
        fake.print("beta\r\n", in: b.id)
        await drain()
        XCTAssertTrue(screenText(first).contains("alpha"))
        XCTAssertFalse(screenText(first).contains("beta"))
        XCTAssertTrue(screenText(second).contains("beta"))

        first.send(Data("ls\n".utf8))
        XCTAssertEqual(fake.sent[a.id], [Data("ls\n".utf8)])
        XCTAssertNil(fake.sent[b.id])

        // Coming back: the same session, the same shell, nothing started twice.
        XCTAssertTrue(store.session(for: a.id) === first)
        _ = await first.startIfNeeded()
        XCTAssertEqual(fake.starts.filter { $0 == a.id }.count, 1)
        XCTAssertTrue(store.isRunning(a.id))
        XCTAssertTrue(fake.stopped.isEmpty)
    }

    func testAScreenClosingDoesNotStopTheShell() async throws {
        let fake = FakeHost()
        let store = TerminalSessions(directory: directory, host: fake.host)
        let record = store.create()
        let session = try XCTUnwrap(store.session(for: record.id))
        var screen: LinuxTerminalViewModel? = LinuxTerminalViewModel(
            sessionId: nil, initCommand: nil, runtime: session.screenRuntime, emulator: session.emulator)
        await screen?.start()
        XCTAssertEqual(fake.starts, [record.id])
        screen?.cancelStartup()
        screen = nil
        XCTAssertTrue(fake.stopped.isEmpty)
        XCTAssertTrue(store.isRunning(record.id))
    }

    func testAShellThatExitsCanBeStartedAgain() async throws {
        let fake = FakeHost()
        let store = TerminalSessions(directory: directory, host: fake.host)
        let record = store.create()
        let session = try XCTUnwrap(store.session(for: record.id))
        _ = await session.startIfNeeded()
        fake.exit(record.id)
        await drain()
        XCTAssertFalse(session.isRunning)
        XCTAssertFalse(store.isRunning(record.id))
        _ = await session.startIfNeeded()
        XCTAssertEqual(fake.starts, [record.id, record.id])
        XCTAssertTrue(session.isRunning)
    }

    func testStartFailureIsReportedAndNothingRuns() async throws {
        let fake = FakeHost()
        fake.bootFailure = "no environment"
        let store = TerminalSessions(directory: directory, host: fake.host)
        let record = store.create()
        let session = try XCTUnwrap(store.session(for: record.id))
        let failure = await session.startIfNeeded()
        XCTAssertEqual(failure, "no environment")
        XCTAssertTrue(fake.starts.isEmpty)
        XCTAssertFalse(session.isRunning)
    }

    func testEndStopsTheShellButKeepsTheTerminalAndDeleteRemovesIt() async throws {
        let fake = FakeHost()
        let store = TerminalSessions(directory: directory, host: fake.host)
        let record = store.create()
        _ = await store.session(for: record.id)?.startIfNeeded()
        store.end(record.id)
        XCTAssertTrue(fake.stopped.contains(record.id))
        XCTAssertFalse(store.isRunning(record.id))
        XCTAssertEqual(store.records.map(\.id), [record.id])
        store.delete(record.id)
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertNil(store.session(for: record.id))
    }

    // MARK: After a relaunch

    func testSavedScreenComesBackAfterARelaunchWithAMarkerBelowIt() async throws {
        let fake = FakeHost()
        let store = TerminalSessions(directory: directory, host: fake.host)
        let record = store.create()
        let session = try XCTUnwrap(store.session(for: record.id))
        _ = await session.startIfNeeded()
        fake.print("one\r\ntwo\r\nmake: done\r\n", in: record.id)
        await drain()
        store.saveOutput()

        // A new launch: no shell runs, but the list and the old screen are there.
        let relaunched = TerminalSessions(directory: directory, host: FakeHost().host)
        XCTAssertFalse(relaunched.isRunning(record.id))
        let restored = try XCTUnwrap(relaunched.session(for: record.id))
        // Nothing is printed until the screen has its size.
        XCTAssertEqual(screenText(restored).trimmingCharacters(in: .whitespacesAndNewlines), "")
        restored.resize(columns: 80, rows: 24)
        let lines = screenText(restored).split(separator: "\n").map(String.init)
        XCTAssertEqual(Array(lines.prefix(3)), ["one", "two", "make: done"])
        XCTAssertEqual(lines.dropFirst(3).first, "Earlier session ended. New shell below.")
        // Printed once: a later resize adds nothing.
        restored.resize(columns: 80, rows: 24)
        XCTAssertEqual(screenText(restored).components(separatedBy: "Earlier session ended").count, 2)
    }

    func testSavedLinesAreKeptWhenTheTerminalWasNeverOpenedAgain() async throws {
        let fake = FakeHost()
        let store = TerminalSessions(directory: directory, host: fake.host)
        let record = store.create()
        _ = await store.session(for: record.id)?.startIfNeeded()
        fake.print("keep me\r\n", in: record.id)
        await drain()
        store.saveOutput()
        // Relaunch, make the session, save again without ever showing it.
        let second = TerminalSessions(directory: directory, host: FakeHost().host)
        _ = second.session(for: record.id)
        second.saveOutput()
        let third = try XCTUnwrap(TerminalSessions(directory: directory, host: FakeHost().host).session(for: record.id))
        XCTAssertEqual(third.savedLines, ["keep me"])
    }

    func testTheShellStartsBelowTheRestoredLines() async throws {
        let fake = FakeHost()
        let store = TerminalSessions(directory: directory, host: fake.host)
        let record = store.create()
        _ = await store.session(for: record.id)?.startIfNeeded()
        fake.print("before\r\n", in: record.id)
        await drain()
        store.saveOutput()
        let nextHost = FakeHost()
        let restored = try XCTUnwrap(TerminalSessions(directory: directory, host: nextHost.host).session(for: record.id))
        // No size reported yet: starting still prints the saved lines first.
        _ = await restored.startIfNeeded()
        nextHost.print("$ ", in: record.id)
        await drain()
        let lines = screenText(restored).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines, ["before", "Earlier session ended. New shell below.", "$"])
    }

    func testDeletingATerminalRemovesItsSavedScreen() async throws {
        let fake = FakeHost()
        let store = TerminalSessions(directory: directory, host: fake.host)
        let record = store.create()
        _ = await store.session(for: record.id)?.startIfNeeded()
        fake.print("secret\r\n", in: record.id)
        await drain()
        store.saveOutput()
        let saved = directory.appendingPathComponent("\(record.id).lines.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path))
        store.delete(record.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
    }

    // MARK: What is saved

    func testSnapshotIsThePrimaryScreenAsPlainLines() {
        let emulator = TerminalEmulator()
        emulator.resize(cols: 20, rows: 5)
        emulator.feed(Data("\u{1B}[31mred\u{1B}[0m  \r\nplain\r\n".utf8))
        // An editor on the other screen is not part of what is saved.
        emulator.feed(Data("\u{1B}[?1049h\u{1B}[2J\u{1B}[HEDITOR".utf8))
        XCTAssertEqual(TerminalSnapshot.lines(of: emulator), ["red", "plain"])
    }

    func testSnapshotKeepsTheLastLinesIncludingScrollback() {
        let emulator = TerminalEmulator()
        emulator.resize(cols: 20, rows: 4)
        for index in 1...30 { emulator.feed(Data("line \(index)\r\n".utf8)) }
        let all = TerminalSnapshot.lines(of: emulator)
        XCTAssertEqual(all.first, "line 1")
        XCTAssertEqual(all.last, "line 30")
        XCTAssertEqual(TerminalSnapshot.lines(of: emulator, limit: 3), ["line 28", "line 29", "line 30"])
    }

    /// Bytes saved from a shell could move the cursor or switch screens when
    /// replayed, and overwrite the lines being restored. Saved lines are text.
    func testReplayCarriesNoControlSequencesFromTheSavedLines() {
        XCTAssertTrue(TerminalSnapshot.replay(of: [], marker: "x").isEmpty)
        let replay = String(decoding: TerminalSnapshot.replay(of: ["a\u{1B}[?1049lb", "c\u{07}"], marker: "ended"), as: UTF8.self)
        XCTAssertEqual(replay, "a[?1049lb\r\nc\r\n\u{1B}[2mended\u{1B}[0m\r\n")
    }

    func testLongSavedLinesWrapOnANarrowerScreenAndLoseNothing() async throws {
        let fake = FakeHost()
        let store = TerminalSessions(directory: directory, host: fake.host)
        let record = store.create()
        let session = try XCTUnwrap(store.session(for: record.id))
        session.emulator.resize(cols: 60, rows: 10)
        _ = await session.startIfNeeded()
        let long = String((0..<50).map { Character(UnicodeScalar(UInt8(65 + $0 % 26))) })
        fake.print(long + "\r\n", in: record.id)
        await drain()
        store.saveOutput()
        let restored = try XCTUnwrap(TerminalSessions(directory: directory, host: FakeHost().host).session(for: record.id))
        // The screen it comes back on is narrower.
        restored.emulator.resize(cols: 20, rows: 10)
        restored.resize(columns: 20, rows: 10)
        let joined = screenText(restored).split(separator: "\n").prefix(3).joined()
        XCTAssertEqual(joined, long)
    }

    // MARK: Review findings

    func testATerminalDeletedWhileStartingLeavesNoShell() async throws {
        let fake = FakeHost()
        let gate = BootGate()
        var host = fake.host
        host.ensureBooted = { await gate.wait(); return nil }
        let store = TerminalSessions(directory: directory, host: host)
        let record = store.create()
        let session = try XCTUnwrap(store.session(for: record.id))
        let starting = Task { await session.startIfNeeded() }
        await drain()
        store.delete(record.id)
        gate.open()
        _ = await starting.value
        await drain()
        XCTAssertTrue(fake.starts.isEmpty)
        XCTAssertFalse(fake.host.isAlive(record.id))
    }

    func testProgramsAreAnsweredWithNoScreenOpen() async throws {
        let fake = FakeHost()
        let store = TerminalSessions(directory: directory, host: fake.host)
        let record = store.create()
        let session = try XCTUnwrap(store.session(for: record.id))
        // A screen attaches and goes away again.
        var screen: LinuxTerminalViewModel? = LinuxTerminalViewModel(
            sessionId: nil, initCommand: nil, runtime: session.screenRuntime, emulator: session.emulator,
            answersEmulator: false)
        await screen?.start()
        screen = nil
        // "Where is the cursor?" The answer goes back to the shell as input.
        fake.print("\u{1B}[6n", in: record.id)
        await drain()
        let answers = (fake.sent[record.id] ?? []).map { String(decoding: $0, as: UTF8.self) }
        XCTAssertTrue(answers.contains { $0.hasPrefix("\u{1B}[") && $0.hasSuffix("R") }, "\(answers)")
    }
}

/// Holds the environment's start until the test lets it finish.
private final class BootGate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    func open() { lock.withLock { opened = true } }
    func wait() async {
        while !lock.withLock({ opened }) { try? await Task.sleep(for: .milliseconds(10)) }
    }
}
