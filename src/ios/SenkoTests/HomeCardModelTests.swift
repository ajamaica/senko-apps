import XCTest
@testable import Senko

@MainActor
final class HomeCardModelTests: XCTestCase {
    /// Records calls; a call whose characteristic is in `holdFor` suspends until `release()`.
    @MainActor private final class FakeRunner {
        var calls: [[String]] = []
        var reply: (output: String, exitCode: Int)?
        var holdFor: Set<String> = []
        var holdTriggers = false
        var onCall: (@MainActor () -> Void)?
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func run(_ command: String, _ args: [String]) async -> (output: String, exitCode: Int)? {
            XCTAssertEqual(command, "apple-homekit")
            calls.append(args)
            onCall?()
            let held = args.first == "trigger" ? holdTriggers
                : args.firstIndex(of: "--characteristic").map { holdFor.contains(args[$0 + 1]) } ?? false
            if held {
                await withCheckedContinuation { waiting.append($0) }
            }
            return reply
        }

        func release() {
            let all = waiting
            waiting = []
            all.forEach { $0.resume() }
        }
    }

    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/home/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func makeModel(_ fake: FakeRunner, body: String? = nil) throws -> HomeCardModel {
        let block = try XCTUnwrap(HomeBlock.parse(body ?? fixture("valid.json")))
        return HomeCardModel(block: block) { await fake.run($0, $1) }
    }

    private func ok(_ value: String) -> (output: String, exitCode: Int) {
        (#"{"ok":true,"tool":"apple-homekit","action":"set","data":{"accessory":"x","characteristic":"c","value":\#(value),"success":true}}"#, 0)
    }

    private func settle(_ fake: FakeRunner, calls: Int) async {
        for _ in 0..<200 where fake.calls.count < calls { await Task.yield() }
        XCTAssertEqual(fake.calls.count, calls)
    }

    // Fixture indices: 0 Floor Lamp (power, brightness), 1 Thermostat (target_temperature),
    // 2 Front Door (lock_target, locked), 3 Porch Light (unreachable).

    func testPowerIsOptimisticThenConfirmed() async throws {
        let fake = FakeRunner()
        let model = try makeModel(fake)
        fake.reply = ok("false")
        fake.onCall = { [unowned model] in
            XCTAssertEqual(model.accessories[0].power, false)   // optimistic while in flight
            XCTAssertTrue(model.pending.contains(HomeControl(index: 0, characteristic: "power")))
        }
        let done = await model.setPower(0, false)
        XCTAssertTrue(done)
        XCTAssertEqual(model.accessories[0].power, false)
        XCTAssertTrue(model.pending.isEmpty)
        XCTAssertEqual(fake.calls, [["set", "--exact", "--name", "Floor Lamp", "--characteristic", "power", "--value", "false"]])
    }

    func testFailureReverts() async throws {
        let fake = FakeRunner()
        let model = try makeModel(fake)
        fake.reply = nil   // rejected or non-zero exit
        let done = await model.setPower(0, false)
        XCTAssertFalse(done)
        XCTAssertEqual(model.accessories[0].power, true)
        XCTAssertTrue(model.pending.isEmpty)

        fake.reply = ("{}", 1)
        let unlocked = await model.setLocked(2, false, confirmed: true)
        XCTAssertFalse(unlocked)
        XCTAssertEqual(model.accessories[2].lock, .locked)
        let bright = await model.setBrightness(0, 5)
        XCTAssertFalse(bright)
        XCTAssertEqual(model.accessories[0].brightness, 70)
    }

    func testUnreachableAndReadOnlyRunNothing() async throws {
        let fake = FakeRunner()
        let model = try makeModel(fake)
        let unreachable = await model.setPower(3, true)
        let noPower = await model.setPower(1, true)             // thermostat: not writable
        let noBrightness = await model.setBrightness(2, 10)
        let outOfRange = await model.setPower(99, true)
        XCTAssertFalse(unreachable || noPower || noBrightness || outOfRange)
        let unknown = await model.trigger("Nope")
        XCTAssertFalse(unknown)
        XCTAssertTrue(fake.calls.isEmpty)
    }

    func testSameNameAccessoriesAreReadOnly() async throws {
        let fake = FakeRunner()
        let model = try makeModel(fake, body: fixture("duplicates.json"))
        let lamps = model.accessories.indices.filter { model.accessories[$0].name.lowercased() == "lamp" }
        XCTAssertEqual(lamps.count, 2)
        for i in lamps {
            let power = await model.setPower(i, false)
            XCTAssertFalse(power)
        }
        XCTAssertTrue(fake.calls.isEmpty)
    }

    func testBrightnessAndTemperatureUseResultValue() async throws {
        let fake = FakeRunner()
        let model = try makeModel(fake)
        fake.reply = ok("40")
        _ = await model.setBrightness(0, 40)
        XCTAssertEqual(model.accessories[0].brightness, 40)
        XCTAssertEqual(fake.calls.last, ["set", "--exact", "--name", "Floor Lamp", "--characteristic", "brightness", "--value", "40"])

        fake.reply = ok("22.5")
        _ = await model.setTargetTemperature(1, 22.74)   // snapped to 0.5 steps
        XCTAssertEqual(model.accessories[1].targetTempC, 22.5)
        XCTAssertEqual(fake.calls.last, ["set", "--exact", "--name", "Thermostat", "--characteristic", "target_temperature", "--value", "22.5"])

        // The reported value wins over the optimistic one.
        fake.reply = ok("23")
        _ = await model.setTargetTemperature(1, 24)
        XCTAssertEqual(model.accessories[1].targetTempC, 23)
    }

    func testBrightnessAndTemperatureAreClamped() async throws {
        let fake = FakeRunner()
        let model = try makeModel(fake)
        fake.reply = (#"{"ok":true}"#, 0)
        _ = await model.setBrightness(0, 250)
        XCTAssertEqual(fake.calls.last?.last, "100")
        _ = await model.setTargetTemperature(1, 5)
        XCTAssertEqual(fake.calls.last?.last, "10")
        _ = await model.setTargetTemperature(1, 99)
        XCTAssertEqual(fake.calls.last?.last, "38")
        _ = await model.setTargetTemperature(1, .nan)
        XCTAssertEqual(fake.calls.last?.last, "10")
    }

    func testLockingNeedsNoConfirmationButUnlockingDoes() async throws {
        let fake = FakeRunner()
        let model = try makeModel(fake)
        XCTAssertTrue(HomeCardModel.requiresConfirmation(locked: false))
        XCTAssertFalse(HomeCardModel.requiresConfirmation(locked: true))

        fake.reply = ok("0")
        let unconfirmed = await model.setLocked(2, false)   // no explicit confirmation
        XCTAssertFalse(unconfirmed)
        XCTAssertTrue(fake.calls.isEmpty)
        XCTAssertEqual(model.accessories[2].lock, .locked)

        let unlocked = await model.setLocked(2, false, confirmed: true)
        XCTAssertTrue(unlocked)
        XCTAssertEqual(model.accessories[2].lock, .unlocked)
        XCTAssertEqual(fake.calls.last, ["set", "--exact", "--name", "Front Door", "--characteristic", "lock_target", "--value", "unlocked"])

        fake.reply = ok("1")
        let relocked = await model.setLocked(2, true)       // locking runs without confirmation
        XCTAssertTrue(relocked)
        XCTAssertEqual(model.accessories[2].lock, .locked)
        XCTAssertEqual(fake.calls.last, ["set", "--exact", "--name", "Front Door", "--characteristic", "lock_target", "--value", "locked"])
    }

    func testSecondWriteToSameControlIsIgnoredWhilePending() async throws {
        let fake = FakeRunner()
        let model = try makeModel(fake)
        fake.holdFor = ["brightness"]
        fake.reply = ok("30")
        let first = Task { await model.setBrightness(0, 30) }
        await settle(fake, calls: 1)

        let second = await model.setBrightness(0, 90)       // same control, still pending → ignored
        XCTAssertFalse(second)
        XCTAssertEqual(fake.calls.count, 1)
        XCTAssertEqual(model.accessories[0].brightness, 30) // the ignored value did not leak into state
        XCTAssertFalse(model.canControl(0, "brightness"))

        fake.release()
        let firstResult = await first.value
        XCTAssertTrue(firstResult)
        XCTAssertTrue(model.canControl(0, "brightness"))
        fake.holdFor = []
        let third = await model.setBrightness(0, 90)        // free again
        XCTAssertTrue(third)
        XCTAssertEqual(fake.calls.count, 2)
    }

    func testControlsOfOneAccessoryAreIndependentAndRevertOnlyTheirField() async throws {
        let fake = FakeRunner()
        let model = try makeModel(fake)
        fake.holdFor = ["power"]
        fake.reply = nil
        let power = Task { await model.setPower(0, false) }
        await settle(fake, calls: 1)
        XCTAssertEqual(model.accessories[0].power, false)

        fake.holdFor = []
        let bright = await model.setBrightness(0, 10)       // different control runs and fails
        XCTAssertFalse(bright)
        XCTAssertEqual(model.accessories[0].brightness, 70) // reverted
        XCTAssertEqual(model.accessories[0].power, false)   // the pending power write is untouched
        XCTAssertTrue(model.isPending(0))

        fake.reply = ok("false")
        fake.release()
        let powerResult = await power.value
        XCTAssertTrue(powerResult)   // reply was read after release: success
        XCTAssertEqual(model.accessories[0].power, false)
        XCTAssertFalse(model.isPending(0))
    }

    func testSceneTriggerAndInFlightGuard() async throws {
        let fake = FakeRunner()
        let model = try makeModel(fake)
        fake.reply = (#"{"ok":true,"data":{"scene":"Movie","triggered":true}}"#, 0)
        let done = await model.trigger("Movie")
        XCTAssertTrue(done)
        XCTAssertEqual(model.lastScene, "Movie")
        XCTAssertNil(model.runningScene)
        XCTAssertEqual(fake.calls, [["trigger", "--exact", "--name", "Movie"]])

        fake.reply = nil
        let failed = await model.trigger("Good Night")
        XCTAssertFalse(failed)
        XCTAssertEqual(model.lastScene, "Movie")   // a failed scene does not show a checkmark
        XCTAssertNil(model.runningScene)

        // One scene at a time: a second trigger while one is running is ignored.
        fake.holdTriggers = true
        fake.reply = (#"{"ok":true}"#, 0)
        let running = Task { await model.trigger("Movie") }
        await settle(fake, calls: 3)
        XCTAssertEqual(model.runningScene, "Movie")
        let second = await model.trigger("Good Night")
        XCTAssertFalse(second)
        XCTAssertEqual(fake.calls.count, 3)
        fake.release()
        let runningResult = await running.value
        XCTAssertTrue(runningResult)
    }

    func testCommandArgumentsAlwaysCarryExactAndPassAllowlist() {
        XCTAssertEqual(HomeCommand.power("Kid's Lamp", true),
                       ["set", "--exact", "--name", "Kid's Lamp", "--characteristic", "power", "--value", "true"])
        XCTAssertEqual(HomeCommand.brightness("A", 150).last, "100")
        XCTAssertEqual(HomeCommand.targetTemperature("A", 21).last, "21")
        XCTAssertEqual(HomeCommand.lock("A", locked: true).last, "locked")
        XCTAssertEqual(HomeCommand.lock("A", locked: false).last, "unlocked")
        XCTAssertEqual(HomeCommand.scene("Good Night"), ["trigger", "--exact", "--name", "Good Night"])
        let all = [HomeCommand.power("A", true), HomeCommand.brightness("A", 5), HomeCommand.targetTemperature("A", 21),
                   HomeCommand.lock("A", locked: true), HomeCommand.scene("Good Night")]
        for args in all {
            XCTAssertEqual(args.dropFirst().first, "--exact", "\(args)")
            XCTAssertNotNil(RichBlockCommandPolicy.shellLine(language: "home", command: HomeCommand.command, args: args), "\(args)")
        }
    }

    func testResultValue() {
        XCTAssertEqual(HomeCommand.resultValue(#"{"ok":true,"data":{"value":true}}"#), .bool(true))
        XCTAssertEqual(HomeCommand.resultValue(#"{"ok":true,"data":{"value":1}}"#), .number(1))
        XCTAssertEqual(HomeCommand.resultValue("{\"ok\":true,\"data\":{\"value\":22.5}}\n"), .number(22.5))
        XCTAssertNil(HomeCommand.resultValue("not json"))
        XCTAssertNil(HomeCommand.resultValue(#"{"ok":true,"data":{"scene":"Movie"}}"#))
    }

    func testControlsShownFollowWritableAndReachable() throws {
        let block = try XCTUnwrap(HomeBlock.parse(fixture("valid.json")))
        let a = block.accessories
        XCTAssertEqual(HomeControls.shown(for: a[0], expanded: true), ["power", "brightness"])
        XCTAssertEqual(HomeControls.shown(for: a[0], expanded: false), ["power"])
        XCTAssertEqual(HomeControls.shown(for: a[1], expanded: true), ["target_temperature"])
        XCTAssertEqual(HomeControls.shown(for: a[1], expanded: false), [])
        XCTAssertEqual(HomeControls.shown(for: a[2], expanded: false), ["lock_target"])
        XCTAssertEqual(HomeControls.shown(for: a[3], expanded: true), [])   // unreachable

        let readOnly = try XCTUnwrap(HomeBlock.parse(fixture("writable.json"))).accessories
        let thermo = try XCTUnwrap(readOnly.first { $0.name == "Thermo" })
        XCTAssertEqual(HomeControls.shown(for: thermo, expanded: true), [])   // writable []
        let dup = try XCTUnwrap(HomeBlock.parse(fixture("duplicates.json"))).accessories
        for a in dup where a.name.lowercased() == "lamp" { XCTAssertEqual(HomeControls.shown(for: a, expanded: true), []) }
    }

    func testRegistryAndHeightFromParsedRows() throws {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "home") == HomeBlockRenderer.self)
        let card = try XCTUnwrap(RichBlockRegistry.attachment(language: "home", body: fixture("valid.json"),
                                                              context: RichBlockContext(messageId: UUID())))
        XCTAssertTrue(card is HomeAttachment)
        XCTAssertEqual(card.cardHeight, 336)   // 12 + 36 + 4 × 48 + 48 + 48 (rows and footer hold 48 Style controls)
        let acc = (0..<10).map { #"{"name":"Lamp \#($0)","category":"light","reachable":true}"# }.joined(separator: ",")
        let many = try XCTUnwrap(HomeBlock.parse(#"{"v":1,"accessories":[\#(acc)]}"#))
        XCTAssertEqual(HomeAttachment.height(for: many), 384)   // 12 + 36 + 6 × 48 + 48, no scenes
        XCTAssertNil(RichBlockRegistry.attachment(language: "home", body: try fixture("unknown_version.json"),
                                                  context: RichBlockContext()))
    }

    /// A card freezes its message id (and history state), so identical blocks in two
    /// messages must not share one attachment.
    func testIdenticalBlocksInDifferentMessagesGetOwnAttachments() throws {
        let markdown = "```home\n\(try fixture("valid.json").trimmingCharacters(in: .whitespacesAndNewlines))\n```\n"
        let blocks = [BlockNode](markdown: markdown)
        let session = MarkdownRenderSession()
        func card(_ id: UUID?) -> HomeAttachment? {
            let out = session.render(blocks: blocks, messageId: id)
            var found: HomeAttachment?
            out.enumerateAttribute(.attachment, in: NSRange(location: 0, length: out.length)) { v, _, _ in
                if let a = v as? HomeAttachment { found = a }
            }
            return found
        }
        let m1 = UUID(), m2 = UUID()
        let a1 = try XCTUnwrap(card(m1)), a2 = try XCTUnwrap(card(m2))
        XCTAssertFalse(a1 === a2)
        XCTAssertEqual(a1.context.messageId, m1)
        XCTAssertEqual(a2.context.messageId, m2)
        XCTAssertTrue(try XCTUnwrap(card(m1)) === a1)   // same message re-render reuses its card
        XCTAssertTrue(try XCTUnwrap(card(m2)) === a2)
    }
}
