import XCTest
import Foundation
@testable import Senko

/// Phase 5 iOS-A: the language service over the bridge, the start card's contract (plan only on open, read to the end,
/// re-armed after a change, single-flight, bound by value, stale shows the card again, restored is inert), the status
/// chip, each refusal's words, the host's stops (project close, background, host keys, a machine edit), the wait loop's
/// thread, and the device's fallback (word completion, outline) in the editor. Machine-facing calls go to a scripted
/// fake (`FakeLspBackend`); the fallback and the editor run on the real engine. Android twin:
/// test code/core/CodeLanguageServiceTest.kt.
@MainActor
final class CodeLanguageServiceTests: XCTestCase {
    nonisolated(unsafe) private var base: URL!
    var clock = Duration.zero
    var baseForTests: URL { base }
    var clockForTests: Duration { get { clock } set { clock = newValue } }
    var machineForTests: BuildMachine { machine }
    func readForTests(_ card: CodeServerStartCard) { read(card) }
    private let machine = BuildMachine(id: UUID(uuidString: "6F1F3C1E-0000-4000-8000-000000000001")!, name: "Test Mac",
                                       host: "127.0.0.1", port: 2222, user: "me")

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeLanguageServiceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        clock = .zero
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    // MARK: Fixtures

    private func service(_ fake: FakeLspBackend, machines: [BuildMachine]? = nil) async -> CodeLanguageService {
        let list = machines ?? [machine]
        let service = CodeLanguageService(project: CodeProjectID(), title: "Demo", backend: fake,
                                          settings: CodeProjectSettingsStore(root: base), machines: { list },
                                          backgroundLimit: .milliseconds(200), watchStore: false)
        addTeardownBlock { @MainActor in service.close() }
        await service.loadServers()
        return service
    }

    /// A service with Python on the test machine and a card for it, opened (planned) and read whole, past its wait.
    private func readyCard(_ fake: FakeLspBackend) async throws -> (CodeLanguageService, CodeServerStartCard) {
        let service = await service(fake)
        service.choose(machine.id, forLanguage: "python")
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        card.useClockForTests({ [unowned self] in self.clock }, armDelay: .seconds(1))
        await card.open()
        XCTAssertEqual(card.phase, .ready)
        read(card)
        return (service, card)
    }

    private func read(_ card: CodeServerStartCard) {
        card.laidOut(version: card.version)
        card.commandSeen(top: true, end: false, version: card.version)
        card.commandSeen(top: false, end: true, version: card.version)
        clock += .milliseconds(1_001)
    }

    private func waitFor(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    // MARK: Plan only on open

    func testPlanIsCalledOnlyWhenACardOpens() async throws {
        let fake = FakeLspBackend()
        let service = await service(fake)
        // The catalogue, the status, choosing a machine and making a card ask the machine nothing.
        XCTAssertEqual(service.status(forLanguage: "python"), .notSetUp(server: "Pyright"))
        service.choose(machine.id, forLanguage: "python")
        XCTAssertEqual(service.status(forLanguage: "python"), .notStarted(server: "Pyright", machine: "Test Mac"))
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        XCTAssertEqual(card.phase, .idle)
        XCTAssertEqual(fake.count(.lspPlan), 0, "no plan before the card opens")
        XCTAssertEqual(fake.count(.lspStart), 0)
        await card.open()
        XCTAssertEqual(fake.count(.lspPlan), 1, "opening the card plans once")
        await card.open()
        XCTAssertEqual(fake.count(.lspPlan), 1, "once per card")
        XCTAssertEqual(fake.count(.lspStart), 0, "a plan starts nothing")
        // The machine choice lives in app data, not in the project.
        XCTAssertEqual(CodeProjectSettingsStore(root: base).settings(service.project).serverHosts["python"], machine.id.uuidString)
        XCTAssertEqual(CodeProjectSettingsStore(root: base).settings(service.project).schema, 3)
    }

    // MARK: The button's gates

    func testStartDisabledUntilTheWholeCommandWasShown() async throws {
        let fake = FakeLspBackend()
        let service = await service(fake)
        service.choose(machine.id, forLanguage: "python")
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        card.useClockForTests({ [unowned self] in self.clock }, armDelay: .seconds(1))
        await card.open()
        let version = card.version
        card.laidOut(version: version)
        clock += .seconds(5)
        XCTAssertFalse(card.canStart(version: version), "laid out and armed, but not read")
        card.commandSeen(top: false, end: true, version: version)
        XCTAssertFalse(card.canStart(version: version), "the end without the top doesn't count")
        card.commandSeen(top: true, end: false, version: version)
        XCTAssertFalse(card.canStart(version: version), "the top alone doesn't count")
        await card.start(version: version)
        XCTAssertEqual(fake.count(.lspStart), 0, "a tap before the end was shown does nothing")
        card.commandSeen(top: false, end: true, version: version)
        XCTAssertTrue(card.canStart(version: version))
        XCTAssertFalse(card.canStart(version: version + 1), "a tap drawn from another version does nothing")
    }

    func testStartWaitsOneSecondAfterLayout() async throws {
        let fake = FakeLspBackend()
        let service = await service(fake)
        service.choose(machine.id, forLanguage: "python")
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        card.useClockForTests({ [unowned self] in self.clock }, armDelay: .seconds(1))
        await card.open()
        card.laidOut(version: card.version)
        card.commandSeen(top: true, end: true, version: card.version)
        card.commandSeen(top: false, end: true, version: card.version)
        clock += .milliseconds(900)
        XCTAssertFalse(card.canStart(version: card.version))
        await card.start(version: card.version)
        XCTAssertEqual(fake.count(.lspStart), 0)
        clock += .milliseconds(200)
        XCTAssertTrue(card.canStart(version: card.version))
    }

    func testDoubleTapStartsOnce() async throws {
        let fake = FakeLspBackend()
        fake.startDelay = 0.3
        let (_, card) = try await readyCard(fake)
        let version = card.version
        async let first: Void = card.start(version: version)
        async let second: Void = card.start(version: version)
        _ = await (first, second)
        await card.start(version: version)
        XCTAssertEqual(fake.count(.lspStart), 1, "one tap's start, however many taps")
        XCTAssertEqual(card.phase, .started(7))
    }

    // MARK: Bound by value; stale

    func testTheShownPlanIsThePlanStarted() async throws {
        let fake = FakeLspBackend()
        let (service, card) = try await readyCard(fake)
        await card.start(version: card.version)
        let sent = try XCTUnwrap(fake.requests(.lspStart).first)
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: sent) as? [String: Any])
        let plan = try XCTUnwrap(request["plan"] as? NSDictionary)
        let shown = try XCTUnwrap(JSONSerialization.jsonObject(with: FakeLspBackend.planObject) as? NSDictionary)
        XCTAssertEqual(plan, shown, "the plan the card showed goes back unchanged")
        XCTAssertEqual(request["server"] as? String, "pyright")
        XCTAssertEqual((request["machine"] as? [String: Any])?["id"] as? String, machine.id.uuidString.lowercased())
        XCTAssertEqual(service.status(forLanguage: "python"), .running(server: "Pyright", machine: "Test Mac", state: .starting))
    }

    func testStalePlanShowsTheCardAgainAndStartsNothing() async throws {
        let fake = FakeLspBackend()
        fake.startFailures = [CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "stale", message: "x")]
        let (_, card) = try await readyCard(fake)
        let first = card.version
        await card.start(version: first)
        XCTAssertEqual(fake.count(.lspStart), 1)
        XCTAssertEqual(fake.count(.lspPlan), 2, "planned again")
        XCTAssertEqual(card.phase, .ready, "shown again, not started")
        XCTAssertEqual(card.version, first + 1)
        XCTAssertTrue(card.changed, "it says it changed")
        XCTAssertFalse(card.readEnd, "to be read again")
        XCTAssertFalse(card.canStart(version: card.version))
        await card.start(version: first)
        await card.start(version: card.version)
        XCTAssertEqual(fake.count(.lspStart), 1, "nothing starts until the new version is read and tapped")
        read(card)
        await card.start(version: card.version)
        XCTAssertEqual(fake.count(.lspStart), 2)
        XCTAssertEqual(card.phase, .started(7))
    }

    func testRestoredCardIsInert() async throws {
        let fake = FakeLspBackend()
        let service = await service(fake)
        let card = CodeServerStartCard(service: service, purpose: .start, server: "pyright", serverName: "Pyright", machine: machine,
                                       restored: true)
        card.useClockForTests({ [unowned self] in self.clock })
        await card.open()
        XCTAssertEqual(card.phase, .restored)
        XCTAssertEqual(fake.count(.lspPlan), 0, "opening a restored card asks nothing")
        read(card)
        await card.start(version: card.version)
        XCTAssertEqual(fake.count(.lspStart), 0, "nothing on it acts")
        await card.checkAgain()
        XCTAssertEqual(fake.count(.lspPlan), 1, "Check again plans it anew")
        XCTAssertEqual(card.phase, .ready)
        XCTAssertEqual(fake.count(.lspStart), 0)
    }

    func testEditedMachineStopsTheCard() async throws {
        let fake = FakeLspBackend()
        var list = [machine]
        let service = CodeLanguageService(project: CodeProjectID(), title: "Demo", backend: fake,
                                          settings: CodeProjectSettingsStore(root: base), machines: { list }, watchStore: false)
        addTeardownBlock { @MainActor in service.close() }
        await service.loadServers()
        service.choose(machine.id, forLanguage: "python")
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        card.useClockForTests({ [unowned self] in self.clock })
        await card.open()
        read(card)
        var edited = machine
        edited.host = "127.0.0.2"
        list = [edited]
        await card.start(version: card.version)
        XCTAssertEqual(card.phase, .refused(.machineChanged))
        XCTAssertEqual(fake.count(.lspStart), 0)
    }

    // MARK: Refusals

    func testEachRefusalShowsItsExplanation() async throws {
        let cases: [(CodeNative.BridgeError, CodeServerRefusal, String)] = [
            (.init(status: CodeNative.Status.invalid, code: "noServer", message: "x"), .noServer, "pyright-langserver"),
            (.init(status: CodeNative.Status.invalid, code: "badPath", message: "x", detail: CodeFailureDetail(pathEntry: "empty")),
             .badPath("empty"), "empty entry"),
            (.init(status: CodeNative.Status.invalid, code: "badPath", message: "x", detail: CodeFailureDetail(pathEntry: "relative")),
             .badPath("relative"), "relative entry"),
            (.init(status: CodeNative.Status.invalid, code: "badPath", message: "x", detail: CodeFailureDetail(pathEntry: "project")),
             .badPath("project"), "inside the work folder"),
            (.init(status: CodeNative.Status.invalid, code: "badPath", message: "x", detail: CodeFailureDetail(pathEntry: "unreadable")),
             .badPath("unreadable"), "couldn’t read the login PATH"),
            (.init(status: CodeNative.Status.invalid, code: "badPath", message: "x"), .badPath(nil), "work folder"),
            (.init(status: CodeNative.Status.invalid, code: "hostKeyUnknown", message: "x",
                   detail: CodeFailureDetail(host: "127.0.0.1", port: 2222, fingerprint: "SHA256:abc")),
             .hostKeyUnknown(.unknown(BuildMachineHostKey(host: "127.0.0.1", port: 2222, fingerprint: "SHA256:abc"))), "isn’t trusted yet"),
            (.init(status: CodeNative.Status.invalid, code: "hostKeyChanged", message: "x",
                   detail: CodeFailureDetail(host: "127.0.0.1", port: 2222, expected: "SHA256:a", actual: "SHA256:b")),
             .hostKeyChanged(.changed(host: "127.0.0.1", port: 2222, expected: "SHA256:a", actual: "SHA256:b")), "changed"),
            (.init(status: CodeNative.Status.invalid, code: "starting", message: "x"), .starting, "starting"),
            (.init(status: CodeNative.Status.invalid, code: "busy", message: "x"), .busy, "already being copied"),
            (.init(status: CodeNative.Status.limit, code: "limit", message: "x"), .limit, "Too many servers"),
            (.init(status: CodeNative.Status.invalid, code: "notConfigured", message: "x"), .notConfigured, "isn’t ready"),
            (.init(status: CodeNative.Status.invalid, code: "network", message: "x"), .network, "Couldn’t reach"),
            (.init(status: CodeNative.Status.invalid, code: "auth", message: "x"), .auth, "didn’t accept"),
            (.init(status: CodeNative.Status.invalid, code: "invalid", message: "x"), .invalid, "refused"),
        ]
        var texts = Set<String>()
        for (error, refusal, words) in cases {
            let fake = FakeLspBackend()
            fake.planFailure = error
            let service = await service(fake)
            service.choose(machine.id, forLanguage: "python")
            let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
            await card.open()
            XCTAssertEqual(card.phase, .refused(refusal), error.code)
            let text = CodeServerMessages.refusal(refusal, server: "pyright", serverName: "Pyright", machine: "Test Mac")
            XCTAssertTrue(text.contains(words), "\(error.code): \(text)")
            XCTAssertFalse(text.contains("PATH=") || text.contains("/usr/bin"), "no PATH text in \(error.code)")
            texts.insert(text)
            XCTAssertEqual(fake.count(.lspStart), 0)
        }
        XCTAssertEqual(texts.count, cases.count, "each refusal reads differently")
        // A closed project's cancel is no refusal.
        let fake = FakeLspBackend()
        fake.planFailure = CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "cancelled", message: "x")
        let service = await service(fake)
        service.choose(machine.id, forLanguage: "python")
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        await card.open()
        XCTAssertEqual(card.phase, .declined)
    }

    // MARK: The chip and the states

    func testChipShowsHostName() async throws {
        let fake = FakeLspBackend()
        let (service, card) = try await readyCard(fake)
        await card.start(version: card.version)
        service.handle([.state(client: 7, server: "pyright", machine: machine.id.uuidString.lowercased(), state: .ready)])
        let status = service.status(forLanguage: "python")
        XCTAssertEqual(status, .running(server: "Pyright", machine: "Test Mac", state: .ready))
        XCTAssertEqual(CodeServerMessages.chip(status).text, "Pyright · Test Mac · Ready")
        service.handle([.state(client: 7, server: "pyright", machine: nil, state: .indexing(title: "x", percent: 40))])
        XCTAssertEqual(CodeServerMessages.chip(service.status(forLanguage: "python")).text, "Pyright · Test Mac · Indexing 40%")
        XCTAssertEqual(CodeServerMessages.chip(.noServer).text, "No language server")
    }

    func testCrashLoopShowsStoppedChip() async throws {
        let fake = FakeLspBackend()
        let (service, card) = try await readyCard(fake)
        await card.start(version: card.version)
        for attempt in 1...3 {
            service.handle([.state(client: 7, server: "pyright", machine: nil, state: .restarting(attempt: attempt))])
            XCTAssertTrue(CodeServerMessages.chip(service.status(forLanguage: "python")).text.hasSuffix("Restarting…"))
        }
        service.handle([.state(client: 7, server: "pyright", machine: nil, state: .stopped(CodeLspStop(kind: "restartLimit")))])
        let status = service.status(forLanguage: "python")
        guard case .stopped(_, _, let stop, let host) = status else { return XCTFail("\(status)") }
        XCTAssertEqual(CodeServerMessages.chip(status).text, "Pyright · Test Mac · Stopped")
        XCTAssertTrue(CodeServerMessages.stopped(stop, host: host, machine: "Test Mac").contains("kept crashing"))
        // The log is offered, and a new start is a new card the person must open and tap.
        let log = await service.log(client: 7)
        XCTAssertEqual(log, "server log")
        XCTAssertEqual(fake.count(.lspStart), 1)
        let again = try XCTUnwrap(service.startCard(forLanguage: "python"))
        XCTAssertEqual(again.phase, .idle, "nothing restarts by itself after the limit")
        XCTAssertNotEqual(again.id, card.id, "a host-minted id per card")
    }

    func testMachineHostAsksEveryTime() async throws {
        let fake = FakeLspBackend()
        let (service, card) = try await readyCard(fake)
        await card.start(version: card.version)
        XCTAssertEqual(fake.count(.lspStart), 1)
        // A started card never starts again.
        await card.start(version: card.version)
        XCTAssertEqual(fake.count(.lspStart), 1)
        service.stop(client: 7)
        let waited1 = await waitFor { fake.count(.lspStop) == 1 }
        XCTAssertTrue(waited1)
        // The next start is another card: opened (planned) and tapped again, nothing remembered.
        let next = try XCTUnwrap(service.startCard(forLanguage: "python"))
        XCTAssertEqual(fake.count(.lspStart), 1)
        next.useClockForTests({ [unowned self] in self.clock })
        await next.open()
        XCTAssertEqual(fake.count(.lspPlan), 2)
        XCTAssertEqual(fake.count(.lspStart), 1, "opening it starts nothing")
        read(next)
        await next.start(version: next.version)
        XCTAssertEqual(fake.count(.lspStart), 2)
    }

    // MARK: The host's stops

    func testHostStopsOnHostKeysMachineEditAndBackground() async throws {
        let fake = FakeLspBackend()
        var list = [machine]
        let service = CodeLanguageService(project: CodeProjectID(), title: "Demo", backend: fake,
                                          settings: CodeProjectSettingsStore(root: base), machines: { list },
                                          backgroundLimit: .milliseconds(200), watchStore: false)
        addTeardownBlock { @MainActor in service.close() }
        await service.loadServers()
        service.choose(machine.id, forLanguage: "python")
        func started() async throws {
            let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
            card.useClockForTests({ [unowned self] in self.clock })
            await card.open()
            read(card)
            await card.start(version: card.version)
        }
        try await started()
        BuildMachineStore.hostKeysChanged()
        let waited2 = await waitFor { service.client(ofServer: "pyright")?.hostStop == .hostKeys }
        XCTAssertTrue(waited2)
        let waited3 = await waitFor { fake.count(.lspStop) == 1 }
        XCTAssertTrue(waited3)

        fake.nextClient = 8
        try await started()
        var edited = machine
        edited.workFolder = "~/elsewhere"
        list = [edited]
        service.machinesChanged()
        XCTAssertEqual(service.client(ofServer: "pyright")?.hostStop, .machineChanged)
        let waited4 = await waitFor { fake.count(.lspStop) == 2 }
        XCTAssertTrue(waited4)

        list = [machine]
        fake.nextClient = 9
        try await started()
        service.scenePhaseChanged(active: false)
        service.scenePhaseChanged(active: true)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(service.client(ofServer: "pyright")?.state.isRunning == true, "back in time: still running")
        service.scenePhaseChanged(active: false)
        let waited5 = await waitFor { service.client(ofServer: "pyright")?.hostStop == .background }
        XCTAssertTrue(waited5)
        let waited6 = await waitFor { fake.count(.lspStop) == 3 }
        XCTAssertTrue(waited6)
    }

    func testWaitLoopRunsOnItsOwnThread() async throws {
        let fake = FakeLspBackend()
        let (service, card) = try await readyCard(fake)
        XCTAssertFalse(service.waitingForTests, "no wait loop before anything started")
        await card.start(version: card.version)
        let waited7 = await waitFor { fake.count(.lspWait) > 0 }
        XCTAssertTrue(waited7)
        let threads = fake.threads(.lspWait)
        XCTAssertFalse(threads.contains { $0.main }, "never the main thread")
        XCTAssertTrue(threads.allSatisfy { $0.name == CodeLspWaitLoop.threadName })
        XCTAssertTrue(fake.threads(.lspPlan).allSatisfy { !$0.main }, "plan off the main thread")
        XCTAssertTrue(fake.threads(.lspStart).allSatisfy { !$0.main }, "start off the main thread")
        // Events reach the service.
        fake.push(#"{"type":"state","client":7,"server":"pyright","host":{"machine":{"id":"x"}},"state":{"state":"ready"}}"#)
        let waited8 = await waitFor { service.client(ofServer: "pyright")?.state == .ready }
        XCTAssertTrue(waited8)
        service.close()
        let calls = fake.count(.lspWait)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertLessThanOrEqual(fake.count(.lspWait), calls + 1, "the loop ends with the project")
    }

    // MARK: The plan and the log stay the person's

    func testPlanAndLogNeverReachSenkosToolLayer() async throws {
        let harness = try CodeSenkoFixture(name: "CodeLspTools", guestVisible: false)
        addTeardownBlock { await harness.tearDown() }
        let fake = FakeLspBackend()
        let recent = try await harness.project("Lsp", ["app.py": "print_value = 1\n"])
        let model = CodeWorkspaceModel(project: recent, coordinator: harness.coordinator, autosaveDelay: .seconds(60))
        model.languageBackendForTests = { session in FakeLspBackend.Routed(fake: fake, real: CodeSessionLspBackend(session: session)) }
        model.senkoLoadVM = { _ in AIChatViewModel() }
        addTeardownBlock { await model.close(answered: true) }
        await model.load()
        await model.open("app.py")
        let language = try XCTUnwrap(model.language)
        let host = try XCTUnwrap(model.senko)
        language.choose(machine.id, forLanguage: "python")
        // (The harness's machine list is the app's store, empty in tests: use a service-made card on the fake's machine.)
        let card = CodeServerStartCard(service: language, purpose: .start, server: "pyright", serverName: "Pyright", machine: machine)
        card.useClockForTests({ [unowned self] in self.clock })
        await card.open()
        let plan = try XCTUnwrap(card.planned?.plan)
        // Printing a plan shows nothing of it (logs, crash reports).
        for printed in [String(describing: plan), String(reflecting: plan), "\(plan)", { var out = ""; dump(plan, to: &out); return out }()] {
            for marker in FakeLspBackend.markers { XCTAssertFalse(printed.contains(marker), printed) }
        }
        _ = await language.log(client: 7)
        // What Senko reads: the prompt section, the per-message note and tool results.
        let note = await host.contextNote()
        var seen = [host.promptSection, note]
        for (name, args) in [("file_read", ["path": "app.py"]), ("file_search", ["pattern": "MARK"]), ("git_status", [:])] {
            let result = await host.handle(name: name, argumentsJSON: codeArgs(args))
            seen.append(result.text)
        }
        seen += CodeAgentTools.definitions.map { "\($0.name) \($0.description)" }
        for text in seen {
            for marker in FakeLspBackend.markers + ["server log"] { XCTAssertFalse(text.contains(marker), "\(marker) in \(text.prefix(200))") }
        }
    }

    // MARK: Project close; file open; the fallback in the editor

    func testProjectCloseStopsTheServerAndOpeningAFileContactsNoMachine() async throws {
        let harness = try CodeSenkoFixture(name: "CodeLspClose", guestVisible: false)
        addTeardownBlock { await harness.tearDown() }
        let fake = FakeLspBackend()
        let recent = try await harness.project("Lsp", ["app.py": "print_value = 1\n", "lib/util.py": "def helper():\n    pass\n"])
        let model = CodeWorkspaceModel(project: recent, coordinator: harness.coordinator, autosaveDelay: .seconds(60))
        model.languageBackendForTests = { session in FakeLspBackend.Routed(fake: fake, real: CodeSessionLspBackend(session: session)) }
        let machines = [machine]
        model.languageMachinesForTests = { machines }
        model.senkoLoadVM = { _ in AIChatViewModel() }
        await model.load()
        await model.open("app.py")
        await model.open("lib/util.py")
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        model.connect(view)
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: 1, col: 8), to: CodeTextPosition(line: 1, col: 8))
        view.insertText("x")
        let language = try XCTUnwrap(model.language)
        XCTAssertEqual(fake.machineCalls, [], "opening files and typing ask no machine anything")
        XCTAssertFalse(language.waitingForTests)

        let card = CodeServerStartCard(service: language, purpose: .start, server: "pyright", serverName: "Pyright", machine: machine)
        card.useClockForTests({ [unowned self] in self.clock })
        await card.open()
        read(card)
        await card.start(version: card.version)
        XCTAssertEqual(card.phase, .started(7))
        await model.close(answered: true)
        let waited9 = await waitFor { fake.stopped.contains(7) }
        XCTAssertTrue(waited9, "closing the project stops its server")
        XCTAssertEqual(language.client(ofServer: "pyright")?.hostStop, .closed)
    }

    func testNoServerUsesWordCompletion() async throws {
        let harness = try CodeSenkoFixture(name: "CodeLspWords", guestVisible: false)
        addTeardownBlock { await harness.tearDown() }
        let recent = try await harness.project("Lsp", ["app.py": "print_value = 1\nprinter = 2\n\n", "other.py": "private_key = 3\n"])
        let model = CodeWorkspaceModel(project: recent, coordinator: harness.coordinator, autosaveDelay: .seconds(60))
        model.senkoLoadVM = { _ in AIChatViewModel() }
        addTeardownBlock { await model.close(answered: true) }
        await model.load()
        await model.open("other.py")
        await model.open("app.py")
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        model.connect(view)
        XCTAssertEqual(model.language?.status(forLanguage: "python"), .notSetUp(server: "Pyright"), "no server: the fallback")
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: 2, col: 0), to: CodeTextPosition(line: 2, col: 0))
        view.insertText("p")
        view.insertText("r")
        let waited10 = await waitFor { model.words != nil }
        XCTAssertTrue(waited10, "words after two identifier characters")
        let words = try XCTUnwrap(model.words?.words)
        XCTAssertEqual(Array(words.prefix(2)), ["printer", "print_value"], "this buffer first, nearest the caret first")
        XCTAssertTrue(words.contains("private_key"), "then the other open buffers")
        // A non-identifier character closes the list.
        view.insertText(" ")
        XCTAssertNil(model.words)
        view.insertText("p")
        view.insertText("r")
        let waited11 = await waitFor { model.words != nil }
        XCTAssertTrue(waited11)
        model.acceptWord("print_value")
        XCTAssertNil(model.words)
        let session = try XCTUnwrap(model.session)
        let tab = try XCTUnwrap(model.active)
        XCTAssertEqual(try session.lines(buffer: tab.buffer, first: 2, count: 1).lines.first?.text, "pr print_value")
        XCTAssertEqual(view.selections.first?.head, CodePos(line: 2, col: 14), "the caret after the word")
    }

    func testOutlineFromTheDevice() async throws {
        let harness = try CodeSenkoFixture(name: "CodeLspOutline", guestVisible: false)
        addTeardownBlock { await harness.tearDown() }
        let recent = try await harness.project("Lsp", ["app.py": "class Shape:\n    def area(self):\n        return 1\n\ndef main():\n    pass\n"])
        let model = CodeWorkspaceModel(project: recent, coordinator: harness.coordinator, autosaveDelay: .seconds(60))
        model.senkoLoadVM = { _ in AIChatViewModel() }
        addTeardownBlock { await model.close(answered: true) }
        await model.load()
        await model.open("app.py")
        let language = try XCTUnwrap(model.language)
        let tab = try XCTUnwrap(model.active)
        let read = await language.outline(buffer: tab.buffer, revision: tab.revision)
        let outline = try XCTUnwrap(read)
        XCTAssertTrue(outline.available)
        let rows = CodeOutlineSymbol.flatten(outline.symbols).map { "\($0.depth) \($0.symbol.name)" }
        XCTAssertEqual(rows, ["0 Shape", "1 area", "0 main"])
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        model.connect(view)
        model.jump(to: CodePos(line: 4, col: 4))
        XCTAssertEqual(view.selections.first?.head, CodePos(line: 4, col: 4))
    }
}

// MARK: Fix round 1

extension CodeLanguageServiceTests {
    /// A service on a clock the test moves (`now`), with a 30 s background limit the timer never reaches in the test.
    private func clockedService(_ fake: FakeLspBackend, clock: @escaping () -> Duration, machines: @escaping @MainActor () -> [BuildMachine]) async -> CodeLanguageService {
        let service = CodeLanguageService(project: CodeProjectID(), title: "Demo", backend: fake,
                                          settings: CodeProjectSettingsStore(root: baseForTests), machines: machines,
                                          backgroundLimit: .seconds(30), watchStore: false, now: clock)
        addTeardownBlock { @MainActor in service.close() }
        await service.loadServers()
        service.choose(machineForTests.id, forLanguage: "python")
        return service
    }

    private func startedClient(_ service: CodeLanguageService) async throws {
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        card.useClockForTests({ [unowned self] in self.clockForTests }, armDelay: .seconds(1))
        await card.open()
        readForTests(card)
        await card.start(version: card.version)
        XCTAssertEqual(card.phase, .started(7))
    }

    func testBackgroundPastTheLimitStopsOnReturnBeforeAnythingElse() async throws {
        let fake = FakeLspBackend()
        var wall = Duration.zero
        let machine = machineForTests
        let service = await clockedService(fake, clock: { wall }, machines: { [machine] })
        try await startedClient(service)
        service.scenePhaseChanged(active: false)
        wall += .seconds(31)   // suspended: the 30 s timer never ran
        // An event the wait loop queued while away is already waiting for the main actor.
        Task { @MainActor in service.handle([.state(client: 7, server: "pyright", machine: nil, state: .ready)]) }
        service.scenePhaseChanged(active: true)
        // Stopped within the call, before the queued event or anything else ran.
        XCTAssertEqual(service.client(ofServer: "pyright")?.hostStop, .background)
        XCTAssertEqual(service.client(ofServer: "pyright")?.state.isRunning, false)
        await Task.yield()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(service.client(ofServer: "pyright")?.state.isRunning, false, "a late event never revives it")
        let stopped = await waitFor { fake.stopped.contains(7) }
        XCTAssertTrue(stopped)
        // The next start is a new card and a new tap.
        let next = try XCTUnwrap(service.startCard(forLanguage: "python"))
        XCTAssertEqual(next.phase, .idle)
        XCTAssertEqual(fake.count(.lspStart), 1)
    }

    func testBackgroundWithinTheLimitKeepsRunning() async throws {
        let fake = FakeLspBackend()
        var wall = Duration.zero
        let machine = machineForTests
        let service = await clockedService(fake, clock: { wall }, machines: { [machine] })
        try await startedClient(service)
        service.scenePhaseChanged(active: false)
        wall += .seconds(10)
        service.scenePhaseChanged(active: true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(service.client(ofServer: "pyright")?.state.isRunning, true)
        XCTAssertNil(service.client(ofServer: "pyright")?.hostStop)
        XCTAssertEqual(fake.count(.lspStop), 0)
    }

    func testMachineEditedDuringAStartStopsTheNewServer() async throws {
        let fake = FakeLspBackend()
        fake.startDelay = 0.4
        var list = [machineForTests]
        let service = await clockedService(fake, clock: { .zero }, machines: { list })
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        card.useClockForTests({ [unowned self] in self.clockForTests }, armDelay: .seconds(1))
        await card.open()
        readForTests(card)
        var edited = machineForTests
        edited.port = 2200
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            list = [edited]
            service.machinesChanged()
        }
        await card.start(version: card.version)
        XCTAssertEqual(card.phase, .refused(.machineChanged))
        let stopped = await waitFor { fake.stopped.contains(7) }
        XCTAssertTrue(stopped, "the server that came up on the edited machine stops at once")
        XCTAssertEqual(service.client(ofServer: "pyright")?.state.isRunning, false)
    }

    func testHostKeyChangedDuringAStartShowsTheCardAgain() async throws {
        let fake = FakeLspBackend()
        fake.startDelay = 0.4
        let machine = machineForTests
        let service = await clockedService(fake, clock: { .zero }, machines: { [machine] })
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        card.useClockForTests({ [unowned self] in self.clockForTests }, armDelay: .seconds(1))
        await card.open()
        readForTests(card)
        let first = card.version
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            BuildMachineStore.hostKeysChanged()
        }
        await card.start(version: first)
        XCTAssertEqual(card.phase, .ready, "shown again")
        XCTAssertEqual(card.version, first + 1)
        XCTAssertTrue(card.changed)
        let stopped = await waitFor { fake.stopped.contains(7) }
        XCTAssertTrue(stopped, "the server started under the old key stops")
        XCTAssertEqual(fake.count(.lspStart), 1)
    }

    func testEndSeenBeforeTopStillCounts() async throws {
        let fake = FakeLspBackend()
        let machine = machineForTests
        let service = await clockedService(fake, clock: { .zero }, machines: { [machine] })
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        card.useClockForTests({ [unowned self] in self.clockForTests }, armDelay: .seconds(1))
        await card.open()
        card.laidOut(version: card.version)
        // A command that fits: both markers report on first display, the end first.
        card.commandVisibility(end: true, version: card.version)
        card.commandVisibility(top: true, version: card.version)
        clockForTests += .seconds(2)
        XCTAssertTrue(card.canStart(version: card.version))
        // Seen top, then end gone off screen and the top seen again: the end was never on screen after the top.
        let other = try XCTUnwrap(service.startCard(forLanguage: "python"))
        other.useClockForTests({ [unowned self] in self.clockForTests }, armDelay: .seconds(1))
        await other.open()
        other.laidOut(version: other.version)
        other.commandVisibility(end: true, version: other.version)
        other.commandVisibility(end: false, version: other.version)
        other.commandVisibility(top: true, version: other.version)
        clockForTests += .seconds(2)
        XCTAssertFalse(other.canStart(version: other.version))
    }

    func testStaleSyncAndRestartBecomesAPlainStart() async throws {
        let fake = FakeLspBackend()
        let machine = machineForTests
        let service = await clockedService(fake, clock: { .zero }, machines: { [machine] })
        try await startedClient(service)
        fake.startFailures = [CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "stale", message: "x")]
        fake.nextClient = 8
        let card = try XCTUnwrap(service.restartCard(forLanguage: "python"))
        card.useClockForTests({ [unowned self] in self.clockForTests }, armDelay: .seconds(1))
        await card.open()
        readForTests(card)
        await card.start(version: card.version)
        XCTAssertEqual(card.purpose, .start, "the old server stopped: the card is a plain start now")
        XCTAssertEqual(card.phase, .ready)
        readForTests(card)
        await card.start(version: card.version)
        XCTAssertEqual(fake.count(.lspSyncRestart), 1)
        XCTAssertEqual(fake.count(.lspStart), 2, "a fresh start, not a sync and restart of the stopped client")
        XCTAssertEqual(card.phase, .started(8))
    }
}

// MARK: Fix round 2

/// A background-time provider the test drives: when it was given back, how much time it says is left, denial, expiry.
@MainActor
final class FakeBackgroundTime {
    var denied = false
    var remaining: Duration? = nil
    private(set) var begun = 0
    private(set) var endedAt: [Int] = []
    private(set) var expire: (@MainActor () -> Void)?
    /// Counts calls of anything the test wants ordered against the hold's end (the fake backend's STOP count).
    var stamp: () -> Int = { 0 }

    func hold(_ expired: @escaping @MainActor () -> Void) -> CodeBackgroundHold {
        begun += 1
        expire = expired
        return CodeBackgroundHold(denied: denied, remaining: { [unowned self] in self.remaining },
                                  end: { [unowned self] in self.endedAt.append(self.stamp()) })
    }
}

extension CodeLanguageServiceTests {
    private func heldService(_ fake: FakeLspBackend, time: FakeBackgroundTime, limit: Duration, grace: Duration = .seconds(3),
                             clock: @escaping () -> Duration = { ContinuousClock.now - CodeLanguageService.clockBase }) async -> CodeLanguageService {
        let machine = machine
        let service = CodeLanguageService(project: CodeProjectID(), title: "Demo", backend: fake,
                                          settings: CodeProjectSettingsStore(root: base), machines: { [machine] },
                                          backgroundLimit: limit, watchStore: false, now: clock,
                                          holdBackground: { expired in time.hold { expired() } }, stopGrace: grace)
        addTeardownBlock { @MainActor in service.close() }
        await service.loadServers()
        service.choose(machine.id, forLanguage: "python")
        time.stamp = { fake.count(.lspStop) }
        return service
    }

    private func start(_ service: CodeLanguageService) async throws {
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        card.useClockForTests({ [unowned self] in self.clock }, armDelay: .seconds(1))
        await card.open()
        read(card)
        await card.start(version: card.version)
    }

    private var stoppedEvent: String {
        #"{"type":"state","client":7,"server":"pyright","host":{"machine":{"id":"x"}},"state":{"state":"stopped","reason":{"kind":"user"}}}"#
    }

    func testBackgroundTimeIsKeptUntilTheMachineSideCloseReturns() async throws {
        let fake = FakeLspBackend()
        fake.stopDelay = 0.8
        let time = FakeBackgroundTime()
        let service = await heldService(fake, time: time, limit: .milliseconds(200))
        time.stamp = { fake.stopsReturned }
        try await start(service)
        service.scenePhaseChanged(active: false)
        let stopped = await waitFor { fake.count(.lspStop) == 1 }
        XCTAssertTrue(stopped)
        XCTAssertEqual(fake.stopWaits, [3_000], "the background stop waits for the machine-side close")
        // The engine has reported the client stopped already; that proves nothing about the shutdown.
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(time.endedAt, [], "kept while the close is still under way")
        let ended = await waitFor(3) { !time.endedAt.isEmpty }
        XCTAssertTrue(ended)
        XCTAssertEqual(time.endedAt, [1], "given back only once the STOP with waitMs returned")
        XCTAssertEqual(service.client(ofServer: "pyright")?.state.isRunning, false)
    }

    func testBackgroundTimeIsGivenBackOnTheInjectedClockAnyway() async throws {
        let fake = FakeLspBackend()
        fake.stopDelay = 4   // a close that never comes in time
        let time = FakeBackgroundTime()
        var wall = Duration.zero
        let service = await heldService(fake, time: time, limit: .seconds(30), grace: .seconds(3), clock: { wall })
        try await start(service)
        service.scenePhaseChanged(active: false)
        wall += .seconds(31)
        let stopped = await waitFor(2) { fake.count(.lspStop) == 1 }
        XCTAssertTrue(stopped)
        wall += .seconds(10)   // past the wait and the grace on the service's own clock
        let ended = await waitFor(1) { !time.endedAt.isEmpty }
        XCTAssertTrue(ended, "the cap is the injected clock's, not a real 3 s")
    }

    func testExpiryHandlerEndsTheTaskEvenWithoutTheService() {
        var handler: (@MainActor () -> Void)?
        var ended: [Int] = []
        let hold = CodeLanguageService.systemHold(begin: { given in handler = { given() }; return 5 }, end: { ended.append($0) },
                                                  remaining: { nil }, expired: { /* the service is gone: nothing */ })
        XCTAssertFalse(hold.denied)
        handler?()
        XCTAssertEqual(ended, [5], "the handler ends the task itself")
        hold.end()
        XCTAssertEqual(ended, [5], "and only once")
        let denied = CodeLanguageService.systemHold(begin: { _ in nil }, end: { ended.append($0) }, remaining: { nil }, expired: {})
        XCTAssertTrue(denied.denied)
    }

    func testStartFinishingAfterTheFirstBackgroundStopIsStillCovered() async throws {
        let fake = FakeLspBackend()
        let time = FakeBackgroundTime()
        let service = await heldService(fake, time: time, limit: .milliseconds(200))
        try await start(service)
        service.scenePhaseChanged(active: false)
        let first = await waitFor { fake.stopped.contains(7) }
        XCTAssertTrue(first)
        // Still away: a start the person tapped before leaving finishes now.
        fake.nextClient = 8
        try await start(service)
        let second = await waitFor(3) { fake.stopped.contains(8) }
        XCTAssertTrue(second, "past the limit already: stopped at once")
    }

    func testStopBeginsBeforeTheSystemTakesTheTimeBack() async throws {
        let fake = FakeLspBackend()
        let time = FakeBackgroundTime()
        time.remaining = .milliseconds(5_300)   // the system lends 5.3 s: the stop starts 5 s before it ends
        let service = await heldService(fake, time: time, limit: .seconds(30))
        try await start(service)
        service.scenePhaseChanged(active: false)
        let stopped = await waitFor(3) { fake.count(.lspStop) == 1 }
        XCTAssertTrue(stopped, "stopped well before the 30 s limit, while time was left to send it")
        XCTAssertEqual(service.client(ofServer: "pyright")?.hostStop, .background)
    }

    func testDeniedBackgroundTimeStopsAtOnce() async throws {
        let fake = FakeLspBackend()
        let time = FakeBackgroundTime()
        time.denied = true
        let service = await heldService(fake, time: time, limit: .seconds(30))
        try await start(service)
        service.scenePhaseChanged(active: false)
        XCTAssertEqual(service.client(ofServer: "pyright")?.hostStop, .background, "no time to watch the limit: stopped now")
    }

    func testExpiryStopsAndGivesTheTimeBack() async throws {
        let fake = FakeLspBackend()
        let time = FakeBackgroundTime()
        let service = await heldService(fake, time: time, limit: .seconds(30))
        try await start(service)
        service.scenePhaseChanged(active: false)
        try XCTUnwrap(time.expire)()
        XCTAssertEqual(service.client(ofServer: "pyright")?.hostStop, .background)
        XCTAssertEqual(time.endedAt.count, 1, "the expiry handler gives the time back")
    }

    func testStartFinishingInTheBackgroundIsWatched() async throws {
        let fake = FakeLspBackend()
        fake.startDelay = 0.3
        let time = FakeBackgroundTime()
        let service = await heldService(fake, time: time, limit: .milliseconds(500))
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        card.useClockForTests({ [unowned self] in self.clock }, armDelay: .seconds(1))
        await card.open()
        read(card)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            service.scenePhaseChanged(active: false)   // left while the start was under way, nothing running yet
        }
        await card.start(version: card.version)
        XCTAssertEqual(time.begun, 1, "background time is held for the server that came up while away")
        let stopped = await waitFor(3) { fake.count(.lspStop) == 1 }
        XCTAssertTrue(stopped, "and it stops at the limit counted from leaving")
    }

    func testNewPlanResetsTheReadGate() async throws {
        let fake = FakeLspBackend()
        fake.startFailures = [CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "stale", message: "x")]
        let service = await service(fake)
        service.choose(machine.id, forLanguage: "python")
        let card = try XCTUnwrap(service.startCard(forLanguage: "python"))
        card.useClockForTests({ [unowned self] in self.clock }, armDelay: .seconds(1))
        await card.open()
        card.laidOut(version: card.version)
        card.commandVisibility(top: true, version: card.version)
        card.commandVisibility(end: true, version: card.version)
        clock += .seconds(2)
        await card.start(version: card.version)
        XCTAssertEqual(card.phase, .ready)
        XCTAssertFalse(card.readEnd, "the new plan's command is read again, whatever the old markers last said")
        XCTAssertFalse(card.readTop)
    }

    func testStaleSyncAndRestartUsesTheChosenMachine() async throws {
        let fake = FakeLspBackend()
        var other = machine
        other = BuildMachine(id: UUID(), name: "Other Mac", host: "127.0.0.2", port: 22, user: "me")
        let list = [machine, other]
        let service = await service(fake, machines: list)
        service.choose(machine.id, forLanguage: "python")
        let first = try XCTUnwrap(service.startCard(forLanguage: "python"))
        first.useClockForTests({ [unowned self] in self.clock }, armDelay: .seconds(1))
        await first.open()
        read(first)
        await first.start(version: first.version)
        service.choose(other.id, forLanguage: "python")
        fake.startFailures = [CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "stale", message: "x")]
        let card = try XCTUnwrap(service.restartCard(forLanguage: "python"))
        XCTAssertEqual(card.machine.id, machine.id, "a sync and restart is for the running server's machine")
        card.useClockForTests({ [unowned self] in self.clock }, armDelay: .seconds(1))
        await card.open()
        read(card)
        await card.start(version: card.version)
        XCTAssertEqual(card.purpose, .start)
        XCTAssertEqual(card.machine.id, other.id, "the plain start goes to the machine chosen now")
        let lastPlan = try XCTUnwrap(fake.requests(.lspPlan).last)
        let machineSent = (try JSONSerialization.jsonObject(with: lastPlan) as? [String: Any])?["machine"] as? [String: Any]
        XCTAssertEqual(machineSent?["id"] as? String, other.id.uuidString.lowercased())
    }
}

/// The machine side of the engine, scripted: a catalogue with Pyright, a plan holding marker strings, starts that give
/// client 7 (then `nextClient`), waits that return what `push` queued, a log. Records every call with its thread.
final class FakeLspBackend: CodeLspBackend, @unchecked Sendable {
    static let markers = ["MARK-MIRROR", "MARK-PATH", "MARK-COMMAND", "MARK-PROGRAM"]
    static let planObject = Data(#"""
    {"server":"pyright","displayName":"Pyright","machineId":"6f1f3c1e-0000-4000-8000-000000000001","machineName":"Test Mac","destination":"me@127.0.0.1:2222","mirror":"/home/me/senko-builds/MARK-MIRROR","program":"/opt/MARK-PROGRAM/pyright-langserver","argv":["/opt/MARK-PROGRAM/pyright-langserver","--stdio"],"searchPath":"/opt/MARK-PATH:/usr/bin","command":"exec \"$SHELL\" -lc 'MARK-COMMAND'"}
    """#.utf8)

    struct Call { let action: CodeAction; let json: Data; let name: String?; let main: Bool }

    private let lock = NSLock()
    private var calls: [Call] = []
    private var queued: [String] = []
    var planFailure: CodeNative.BridgeError?
    var startFailures: [CodeNative.BridgeError] = []
    var startDelay: TimeInterval = 0
    var nextClient: UInt64 = 7
    /// How long a STOP with `waitMs` takes to see the machine-side close.
    var stopDelay: TimeInterval = 0
    private(set) var stopsReturned = 0
    /// The `waitMs` each STOP asked for (nil: none).
    var stopWaits: [Int?] {
        requests(.lspStop).map { (try? JSONSerialization.jsonObject(with: $0) as? [String: Any])?["waitMs"] as? Int }
    }

    func call(_ action: CodeAction, json: Data) throws -> Data {
        lock.withLock { calls.append(Call(action: action, json: json, name: Thread.current.name, main: Thread.isMainThread)) }
        switch action {
        case .lspServers:
            return Data(#"[{"server":"pyright","displayName":"Pyright","languages":["python"],"host":"machine","rootMarkers":["pyproject.toml"],"found":[],"clients":[]},{"server":"rust-analyzer","displayName":"rust-analyzer","languages":["rust"],"host":"machine","rootMarkers":["Cargo.toml"],"found":[],"clients":[]}]"#.utf8)
        case .lspPlan:
            if let planFailure { throw planFailure }
            return Data(#"{"plan":"#.utf8) + Self.planObject + Data(#","facts":["syncsProject","runsWithYourAccount","mayRunProjectCode","projectFilesChooseWhatRuns","restartsAfterCrash","projectInterpreter","futureFact"],"restartLimit":3}"#.utf8)
        case .lspStart, .lspSyncRestart:
            if startDelay > 0 { Thread.sleep(forTimeInterval: startDelay) }
            if let failure = lock.withLock({ startFailures.isEmpty ? nil : startFailures.removeFirst() }) { throw failure }
            return Data("{\"client\":\(lock.withLock { nextClient })}".utf8)
        case .lspStop:
            // As the engine does: the client is reported stopped inside the STOP call, before its shutdown has left.
            let object = (try? JSONSerialization.jsonObject(with: json) as? [String: Any]) ?? [:]
            let client = (object["client"] as? NSNumber)?.uint64Value ?? 0
            push("{\"type\":\"state\",\"client\":\(client),\"server\":\"pyright\",\"host\":{\"machine\":{\"id\":\"x\"}},\"state\":{\"state\":\"stopped\",\"reason\":{\"kind\":\"user\"}}}")
            guard let wait = object["waitMs"] as? Int, wait > 0 else { return Data() }
            // `waitMs`: returns once the machine-side connection closed (here: after `stopDelay`).
            Thread.sleep(forTimeInterval: stopDelay)
            lock.withLock { stopsReturned += 1 }
            return Data(#"{"closed":true}"#.utf8)
        case .lspWait:
            let events = lock.withLock { () -> [String] in defer { queued = [] }; return queued }
            if events.isEmpty { Thread.sleep(forTimeInterval: 0.05) }
            return Data("{\"events\":[\(events.joined(separator: ","))],\"more\":false}".utf8)
        case .lspLog:
            return Data(#"{"text":"server log"}"#.utf8)
        default:
            throw CodeNative.BridgeError(status: CodeNative.Status.invalid, code: "noServer", message: "x")
        }
    }

    func push(_ event: String) { lock.withLock { queued.append(event) } }

    func count(_ action: CodeAction) -> Int { lock.withLock { calls.filter { $0.action == action }.count } }
    func requests(_ action: CodeAction) -> [Data] { lock.withLock { calls.filter { $0.action == action }.map(\.json) } }
    func threads(_ action: CodeAction) -> [(name: String?, main: Bool)] {
        lock.withLock { calls.filter { $0.action == action }.map { ($0.name, $0.main) } }
    }

    /// Calls that contact a machine (plan, start, sync and restart, peek).
    var machineCalls: [CodeAction] {
        lock.withLock { calls.map(\.action).filter { [.lspPlan, .lspStart, .lspSyncRestart, .lspPeek].contains($0) } }
    }

    var stopped: [UInt64] {
        requests(.lspStop).compactMap { (try? JSONSerialization.jsonObject(with: $0) as? [String: Any])?["client"] as? UInt64 }
    }

    /// The fake for the machine's actions, the real engine for the device's own (word completion, outline).
    final class Routed: CodeLspBackend, @unchecked Sendable {
        let fake: FakeLspBackend
        let real: CodeLspBackend

        init(fake: FakeLspBackend, real: CodeLspBackend) {
            self.fake = fake
            self.real = real
        }

        func call(_ action: CodeAction, json: Data) throws -> Data {
            switch action {
            case .wordComplete, .outline: try real.call(action, json: json)
            default: try fake.call(action, json: json)
            }
        }
    }
}
