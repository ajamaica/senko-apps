import XCTest
@testable import Senko

/// Black-box pins for the device-tool permission manager (AS spec §8): the
/// stored levels, the command registry, the ask-once queue and the prompt's
/// argument preview.
@MainActor
final class OffloadPermissionCharacterizationTests: XCTestCase {
    private var snapshot: DefaultsSnapshot!
    private let manager = OffloadPermissionManager.shared
    private let command = "apple-healthkit"

    override func setUp() async throws {
        snapshot = DefaultsSnapshot(OffloadPermissionManager.allCommands.map { "offloadPermission.\($0.name)" }
                                    + ["offloadPermission.char-unknown"])
    }

    override func tearDown() async throws {
        if let pending = manager.pendingRequest { manager.respond(to: pending.id, allowed: false) }
        for sid in ["char-a", "char-b", OFFLOAD_GLOBAL_SESSION_ID] { manager.resetSessionGrants(for: sid) }
        snapshot.restore()
    }

    // MARK: Storage

    func testLevelsAreStoredAsIntsUnderPerCommandKeys() {
        XCTAssertEqual(OffloadPermissionLevel.allCases.map(\.rawValue), [0, 1, 2])
        manager.setPermissionLevel(.notAllowed, for: command)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "offloadPermission.apple-healthkit") as? Int, 2)
        manager.setPermissionLevel(.askOnce, for: command)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "offloadPermission.apple-healthkit") as? Int, 1)
        UserDefaults.standard.set(7, forKey: "offloadPermission.apple-healthkit")
        XCTAssertEqual(manager.permissionLevel(for: command), .bypass, "unknown raw value reads as bypass")
        UserDefaults.standard.removeObject(forKey: "offloadPermission.apple-healthkit")
        XCTAssertEqual(manager.permissionLevel(for: command), .bypass, "absent → registry default")
        UserDefaults.standard.removeObject(forKey: "offloadPermission.senko-docs")
        XCTAssertEqual(manager.permissionLevel(for: "senko-docs"), .askOnce)
        XCTAssertEqual(manager.permissionLevel(for: "char-unknown"), .bypass, "unregistered command")
    }

    func testSetAllBypassWritesZeroForEveryCommand() {
        manager.setPermissionLevel(.notAllowed, for: "apple-photos")
        manager.setAllBypass()
        for info in OffloadPermissionManager.allCommands {
            XCTAssertEqual(UserDefaults.standard.object(forKey: "offloadPermission.\(info.name)") as? Int, 0, info.name)
        }
    }

    // MARK: Registry

    /// Flag off it is today's list; flag on, `senko-code` comes right after `senko-images` (Phase 3 Task 9).
    func testCommandRegistry() {
        func rows(_ commands: [OffloadCommandInfo]) -> [String] {
            commands.map { c -> String in
                "\(c.name) \(c.category.rawValue) settings=\(c.showInSettings) default=\(c.defaultLevel.rawValue) dispatch=\(c.checkedAtDispatch)"
            }
        }
        let today = [
            "apple-healthkit Privacy settings=true default=0 dispatch=false",
            "apple-calendar Privacy settings=true default=0 dispatch=false",
            "apple-reminders Privacy settings=true default=0 dispatch=false",
            "apple-contacts Privacy settings=true default=0 dispatch=false",
            "apple-photos Privacy settings=true default=0 dispatch=false",
            "apple-location Privacy settings=true default=0 dispatch=false",
            "apple-homekit Privacy settings=true default=0 dispatch=false",
            "apple-clipboard Privacy settings=true default=0 dispatch=false",
            "senko-docs Privacy settings=true default=1 dispatch=true",
            "senko-sheets Privacy settings=true default=1 dispatch=true",
            "senko-slides Privacy settings=true default=1 dispatch=true",
            "senko-videos Privacy settings=true default=1 dispatch=true",
            "senko-images Privacy settings=true default=1 dispatch=true",
            "senko-browser-script Privacy settings=true default=0 dispatch=true",
            "apple-sensors Privacy settings=true default=0 dispatch=false",
            "apple-speak Media settings=false default=0 dispatch=false",
            "apple-speech Media settings=false default=0 dispatch=false",
            "apple-player Media settings=false default=0 dispatch=false",
            "apple-media Media settings=false default=0 dispatch=false",
            "apple-device System settings=false default=0 dispatch=false",
            "apple-notification System settings=false default=0 dispatch=false",
            "apple-alarm System settings=false default=0 dispatch=false",
            "apple-open System settings=false default=0 dispatch=false",
            "apple-maps System settings=false default=0 dispatch=false",
            "apple-weather System settings=false default=0 dispatch=false",
            "apple-nlp System settings=false default=0 dispatch=false",
            "apple-vision System settings=false default=0 dispatch=false",
        ]
        XCTAssertEqual(rows(OffloadPermissionManager.commands(code: false)), today)
        var withCode = today
        withCode.insert(contentsOf: ["senko-code Privacy settings=true default=1 dispatch=true",
                                     "senko-machines Privacy settings=true default=0 dispatch=false"],
                        at: withCode.firstIndex(of: "senko-images Privacy settings=true default=1 dispatch=true")! + 1)
        XCTAssertEqual(rows(OffloadPermissionManager.commands(code: true)), withCode)
        XCTAssertEqual(rows(OffloadPermissionManager.allCommands), CodeFeature.isEnabled ? withCode : today)
        XCTAssertEqual(OFFLOAD_GLOBAL_SESSION_ID, "offload-global")
        XCTAssertEqual(OffloadPermissionManager.extractOffloadCommand(from: "  /usr/bin/apple-photos list"), "apple-photos")
        XCTAssertNil(OffloadPermissionManager.extractOffloadCommand(from: "senko-docs create x"), "checked at dispatch")
        XCTAssertNil(OffloadPermissionManager.extractOffloadCommand(from: "sh -c 'apple-photos list'"))
    }

    // MARK: Checks

    func testBypassAllowsAndNotAllowedDeniesWithTheSettingsLink() async {
        manager.setPermissionLevel(.bypass, for: command)
        guard case .allowed = await manager.checkPermission(for: command, sessionId: "char-a") else {
            return XCTFail("bypass allows")
        }
        manager.setPermissionLevel(.notAllowed, for: command)
        guard case .denied(let message) = await manager.checkPermission(for: command, sessionId: "char-a") else {
            return XCTFail("not allowed denies")
        }
        XCTAssertEqual(message, "Permission denied: the user has disabled 'apple-healthkit'. To enable it, go to Settings > Permissions or tap: [Open Permissions](senko://settings/permissions)")
    }

    private func waitForPrompt(excluding id: String? = nil) async -> PermissionRequest? {
        for _ in 0..<100 {
            if let p = manager.pendingRequest, p.id != id { return p }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }

    private func requirePrompt(excluding id: String? = nil) async throws -> PermissionRequest {
        let prompt = await waitForPrompt(excluding: id)
        return try XCTUnwrap(prompt, "a permission prompt appears")
    }

    func testAskOncePromptsOnceAndRemembersTheGrantPerSession() async throws {
        manager.setPermissionLevel(.askOnce, for: command)
        let first = Task { await manager.checkPermission(for: command, sessionId: " char-a ", fullCommand: "apple-healthkit steps --today") }
        let prompt = try await requirePrompt()
        XCTAssertEqual(prompt.commandName, command)
        XCTAssertEqual(prompt.displayLabel, "Health")
        XCTAssertEqual(prompt.fullCommand, "apple-healthkit steps --today")
        manager.respond(to: prompt.id, allowed: true)
        guard case .allowed = await first.value else { return XCTFail("granted") }
        XCTAssertNil(manager.pendingRequest)

        // Same (trimmed) session: no prompt.
        guard case .allowed = await manager.checkPermission(for: command, sessionId: "char-a") else {
            return XCTFail("grant remembered")
        }
        // Another session asks again; a decline is reported with the link.
        let other = Task { await manager.checkPermission(for: command, sessionId: "char-b") }
        let second = try await requirePrompt()
        manager.respond(to: second.id, allowed: false)
        guard case .denied(let message) = await other.value else { return XCTFail("declined") }
        XCTAssertEqual(message, "Permission denied: the user declined 'apple-healthkit' for this session. To change permissions: [Open Permissions](senko://settings/permissions)")

        // Grants are dropped per session.
        manager.resetSessionGrants(for: "char-a")
        let again = Task { await manager.checkPermission(for: command, sessionId: "char-a") }
        let third = try await requirePrompt()
        manager.respond(to: third.id, allowed: false)
        _ = await again.value
    }

    func testEmptySessionUsesTheGlobalBucket() async throws {
        manager.setPermissionLevel(.askOnce, for: command)
        let first = Task { await manager.checkPermission(for: command, sessionId: nil) }
        let prompt = try await requirePrompt()
        manager.respond(to: prompt.id, allowed: true)
        _ = await first.value
        guard case .allowed = await manager.checkPermission(for: command, sessionId: "   ") else {
            return XCTFail("blank id shares the global grant")
        }
    }

    func testConcurrentAsksAreServedOneAtATime() async throws {
        manager.setPermissionLevel(.askOnce, for: command)
        manager.setPermissionLevel(.askOnce, for: "apple-photos")
        let a = Task { await manager.checkPermission(for: command, sessionId: "char-a") }
        let first = try await requirePrompt()
        let b = Task { await manager.checkPermission(for: "apple-photos", sessionId: "char-a") }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(manager.pendingRequest?.id, first.id, "the second request waits behind the first")
        manager.respond(to: first.id, allowed: true)
        let second = try await requirePrompt(excluding: first.id)
        XCTAssertEqual(second.commandName, "apple-photos")
        manager.respond(to: second.id, allowed: true)
        _ = await (a.value, b.value)
    }

    func testUnansweredPromptTimesOutAsDenied() async throws {
        manager.setPermissionLevel(.askOnce, for: command)
        let started = Date()
        let result = await manager.checkPermission(for: command, sessionId: "char-a", timeout: 0.3)
        guard case .denied(let message) = result else { return XCTFail("expired prompt denies") }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertTrue(message.contains("senko://settings/permissions"), message)
        XCTAssertNil(manager.pendingRequest)
    }

    // MARK: Argument preview

    func testPromptArgumentPreview() async throws {
        manager.setPermissionLevel(.askOnce, for: command)
        let cases: [(String, [String])] = [
            ("apple-healthkit", []),
            ("apple-healthkit steps --today", ["Action=steps", "today=true"]),
            ("apple-healthkit query --type steps --limit 5 extra", ["Action=query", "type=steps", "limit=5", "arg=extra"]),
            ("apple-healthkit --verbose -n 3", ["verbose=true", "n=3"]),
            ("apple-healthkit read --a --b x", ["Action=read", "a=true", "b=x"]),
            ("apple-healthkit list > out.json && python3 -c \"print(1)\"", ["Action=list"]),
            ("apple-healthkit list | head -n 2", ["Action=list"]),
            ("apple-healthkit list; rm -rf /", ["Action=list;", "arg=rm", "rf=/"]),
        ]
        for (full, expected) in cases {
            let task = Task { await manager.checkPermission(for: command, sessionId: "char-a", fullCommand: full) }
            let prompt = try await requirePrompt()
            XCTAssertEqual(prompt.parsedArguments.map { "\($0.key)=\($0.value)" }, expected, full)
            manager.respond(to: prompt.id, allowed: false)
            _ = await task.value
        }
    }
}
