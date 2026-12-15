import Foundation
import XCTest
@testable import Senko

/// Connected-service commands of one chat run one at a time; other chats' run
/// alongside; a queued command stops with the run.
@MainActor
final class ConnectedServiceCommandsTests: XCTestCase {
    func testOnlyTheConnectedServicesClientIsSerialised() {
        for command in ["senko-mcp-cli call notes search --input '{}'", "/usr/local/bin/senko-mcp-cli tools notes",
                        "cd /tmp && senko-mcp-cli list", "x=$(senko-mcp-cli tools a)"] {
            XCTAssertEqual(ConnectedServiceCommands.key(command: command, sessionId: "made-up"), "chat:made-up", command)
        }
        for command in ["ls -la", "python3 senko-mcp-cli.py", "cat notes/senko-mcp-client.txt"] {
            XCTAssertNil(ConnectedServiceCommands.key(command: command, sessionId: "made-up"), command)
        }
    }

    /// Runs one fake command in the slot and records when it ran.
    private static func run(_ key: String, slots: ChatCommandSlots, log: Log) async throws {
        try await ConnectedServiceCommands.waitForSlot(key, slots: slots) { false }
        log.add("start \(key)")
        try? await Task.sleep(for: .milliseconds(300))
        log.add("end \(key)")
        await slots.give(key)
    }

    @MainActor private final class Flag { var on = false }

    @MainActor private final class Log {
        var lines: [String] = []
        func add(_ line: String) { lines.append(line) }
    }

    func testTwoCallsOfOneChatDoNotOverlap() async throws {
        let slots = ChatCommandSlots(), log = Log()
        async let a: Void = Self.run("chat:a", slots: slots, log: log)
        async let b: Void = Self.run("chat:a", slots: slots, log: log)
        _ = try await (a, b)
        XCTAssertEqual(log.lines, ["start chat:a", "end chat:a", "start chat:a", "end chat:a"])
    }

    func testTwoChatsStillRunInParallel() async throws {
        let slots = ChatCommandSlots(), log = Log()
        async let a: Void = Self.run("chat:a", slots: slots, log: log)
        async let b: Void = Self.run("chat:b", slots: slots, log: log)
        _ = try await (a, b)
        XCTAssertEqual(Array(log.lines.prefix(2)).sorted(), ["start chat:a", "start chat:b"], "both started before either ended")
    }

    func testAQueuedCallStopsWithTheRun() async throws {
        let slots = ChatCommandSlots()
        let took = await slots.take("chat:a")
        XCTAssertTrue(took)
        let stop = Flag()
        let waiting = Task { @MainActor in
            try await ConnectedServiceCommands.waitForSlot("chat:a", slots: slots) { stop.on }
        }
        try await Task.sleep(for: .milliseconds(150))
        stop.on = true
        do {
            try await waiting.value
            XCTFail("a queued command must not start after Stop")
        } catch is CancellationError {}
        let free = await slots.take("chat:a")
        XCTAssertFalse(free, "the running command still holds the slot")
        let cancelled = Task { @MainActor in try await ConnectedServiceCommands.waitForSlot("chat:a", slots: slots) { false } }
        cancelled.cancel()
        do { try await cancelled.value; XCTFail("cancelled") } catch is CancellationError {}
    }
}
