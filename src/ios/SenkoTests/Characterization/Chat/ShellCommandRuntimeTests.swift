import XCTest
@testable import Senko

@MainActor final class ShellCommandRuntimeTests: XCTestCase {
    private let fixture = SharedSessionFixture()
    private var vm: AIChatViewModel!
    private var session = ""

    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        try await Task.detached { try SandboxKernel.shared.boot() }.value
        session = await fixture.makeSession()
        vm = AIChatViewModel(); vm.sessionId = session
        await ExecutionCoordinator.shared.mountForSession(session)
    }
    override func tearDown() async throws {
        vm = nil
        await fixture.cleanUp()
    }
    func testBundledRulesExcludeHeredocBodiesAndDetectFollowingShell() {
        XCTAssertFalse(BashismDetector.rulesByName.isEmpty)
        let result = BashismDetector.detect("cat <<EOF\nx+=1\nEOF\narr=(1 2)")
        XCTAssertEqual(result.hits.map(\.ruleName), ["array-def"])
        XCTAssertEqual(result.hits.map(\.line), [4])
        XCTAssertTrue(result.needsBash)
        XCTAssertTrue(result.mustSwitchInterpreter)
        XCTAssertFalse(result.hasSilent)
    }
    func testDefaultResultRetainsItsClippingContract() async throws {
        let response = try await vm.executeCommand("head -c 20000 /dev/zero | tr '\\0' a") { _ in }
        XCTAssertEqual(response.exitCode, 0)
        XCTAssertEqual(response.output, TerminalOutput.clipped(String(repeating: "a", count: 20000), limit: 15000))
    }
    func testCompleteResultCleansTerminalCodesWithoutClipping() async throws {
        let response = try await vm.executeCommandWithFullOutput("printf '\\033[31m'; head -c 20000 /dev/zero | tr '\\0' a; printf '\\033[0m'") { _ in }
        XCTAssertEqual(response.exitCode, 0)
        XCTAssertEqual(response.output, String(repeating: "a", count: 20000))
    }
    func testLineCallbacksArriveOnMainQueueInOrder() async throws {
        var lines: [String] = []
        let response = try await vm.executeCommand("printf 'first\\nsecond\\nthird\\n'") { line in
            dispatchPrecondition(condition: .onQueue(.main))
            lines.append(line)
        }
        XCTAssertEqual(response.exitCode, 0)
        XCTAssertEqual(lines.joined(separator: "\n").split(separator: "\n").map(String.init), ["first", "second", "third"])
    }
    func testMissingSessionDoesNotStartACommand() async throws {
        vm.sessionId = nil
        let response = try await vm.executeCommand("echo missing-session-fixture") { _ in XCTFail("No output expected") }
        XCTAssertEqual(response.exitCode, -1)
        XCTAssertEqual(response.output, "Error: no session")
        XCTAssertFalse(ShellCommandRingBuffer.syncSnapshot.contains { $0.command == "echo missing-session-fixture" })
    }
    func testWrapperPreservesScriptBytesAndRemovesItsTemporaryFile() async throws {
        // A shell function substitutes only the Bash executable. The wrapper's
        // mktemp, base64 transport, file execution and cleanup run in the runtime.
        let script = "printf '%s\\n' \"$0\"\ncat <<'END'\nquotes ' \" $() 🧪\nx+=1\nEND"
        let wrapped = "bash() { sh \"$@\"; };\n" + AIChatViewModel.bashScriptInvocation(script)
        let result = try await ExecutionCoordinator.shared.execute(sessionId: session, command: wrapped,
            timeout: 15, lineCallback: { @Sendable _ in }, pidCallback: { @Sendable _ in })
        XCTAssertEqual(result.exitCode, 0, result.output)
        let lines = result.output.components(separatedBy: "\n")
        let path = try XCTUnwrap(lines.first)
        XCTAssertTrue(path.hasPrefix("/tmp/senko-bash-"), result.output)
        XCTAssertEqual(lines.dropFirst().joined(separator: "\n"), "quotes ' \" $() 🧪\nx+=1\n")
        let cleanup = try await vm.executeCommand("test ! -e '\(path)'") { _ in }
        XCTAssertEqual(cleanup.exitCode, 0)
    }
    func testWrapperPreservesNonzeroExitAndCleansUp() async throws {
        let wrapped = "bash() { sh \"$@\"; };\n" + AIChatViewModel.bashScriptInvocation("printf '%s\\n' \"$0\"\nexit 7")
        let result = try await ExecutionCoordinator.shared.execute(sessionId: session, command: wrapped,
            timeout: 15, lineCallback: { @Sendable _ in }, pidCallback: { @Sendable _ in })
        XCTAssertEqual(result.exitCode, 7, result.output)
        let path = try XCTUnwrap(result.output.components(separatedBy: "\n").first)
        XCTAssertTrue(path.hasPrefix("/tmp/senko-bash-"), result.output)
        let cleanup = try await vm.executeCommand("test ! -e '\(path)'") { _ in }
        XCTAssertEqual(cleanup.exitCode, 0)
    }
}
