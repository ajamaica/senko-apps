import XCTest
@testable import Senko

/// Voice spec §9.1–§9.2 / §17.3 G9: the cloud TTS queue. A two-member voice
/// output group points at stub hosts answered by a URL-protocol stub, so the
/// queue's fail-over, stickiness and failure reporting are observed end to end.
/// The providers are built by the app's factory with their own URLSession, so
/// the two members point at a loopback HTTP server (`/a…` and `/b…`).
@MainActor
final class VoiceOutputQueueCharacterizationTests: XCTestCase {
    private var swap: SharedProviderConfigSwap?
    private var saved: [String: Any?] = [:]
    private var savedOutput: String?
    private let player = VoiceOutputPlayer.shared
    private var server: LoopbackHTTPServer?
    private let plan = Plan()

    final class Plan: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [String: Int] = [:]
        func set(_ v: [String: Int]) { lock.lock(); value = v; lock.unlock() }
        func get() -> [String: Int] { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// Requests seen per member ("a" / "b"), in order.
    private func hits() -> [String] { (server?.hits() ?? []).map { String($0.path.dropFirst().prefix(1)) } }
    private func lastBody() -> [String: Any]? {
        server?.hits().last.flatMap { try? JSONSerialization.jsonObject(with: $0.body) as? [String: Any] }
    }
    private static let keys = ["voice.output.readRepliesAloud", "voice.output.speedMultiplier", "voice.output.muted",
                               AIDataSharingConsent.key]

    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        for k in Self.keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        savedOutput = VoiceSelectionStore.shared.outputEntryId
        VoiceSelectionStore.shared.outputEntryId = nil
        player.stopAll()
        player.resetActiveModel()
        plan.set([:])
        let plan = self.plan
        server = try LoopbackHTTPServer { path, _ in
            let member = String(path.dropFirst().prefix(1))
            let status = plan.get()[member] ?? 404
            return (status, status == 200 ? VoiceInputStateMachineCharacterizationTests.wav(seconds: 0.2) : Data("err".utf8))
        }
    }

    override func tearDown() async throws {
        server?.stop()
        player.stopAll()
        player.resetActiveModel()
        swap?.restore()
        VoiceSelectionStore.shared.outputEntryId = savedOutput
        for (k, v) in saved {
            if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    /// Two OpenAI-compatible TTS instances on stub hosts, grouped A then B.
    private func installGroup() {
        let a = ProviderInstance(id: "tts-a-\(UUID().uuidString.prefix(6))", label: "A", providerType: .openAI,
                                 credentialType: .apiKey, customBaseURL: (server?.baseURL ?? "") + "/a")
        let b = ProviderInstance(id: "tts-b-\(UUID().uuidString.prefix(6))", label: "B", providerType: .openAI,
                                 credentialType: .apiKey, customBaseURL: (server?.baseURL ?? "") + "/b")
        let ea = ModelEntry(providerInstanceId: a.id, model: LLMModel(id: "voice-a", displayName: "Voice A", provider: "openai",
                                                                      modalityOverride: [.audioOutput]))
        let eb = ModelEntry(providerInstanceId: b.id, model: LLMModel(id: "voice-b", displayName: "Voice B", provider: "openai",
                                                                      modalityOverride: [.audioOutput]))
        let group = ModelGroup(id: "voice-out-\(UUID().uuidString.prefix(6))", name: "Out", memberEntryIds: [ea.id, eb.id])
        var config = ProviderGraph.config(instances: [a, b], entries: [ea, eb], groups: [group])
        config.voiceOutputGroupId = group.id
        swap = SharedProviderConfigSwap(config)
    }

    private func waitFor(_ timeout: Double = 10, _ cond: () -> Bool) async {
        let end = Date().addingTimeInterval(timeout)
        while !cond(), Date() < end { try? await Task.sleep(for: .milliseconds(25)) }
    }

    // MARK: Preferences (§9.1, §2.1)

    func testOutputPreferenceKeysAndSpeedSteps() {
        UserDefaults.standard.removeObject(forKey: "voice.output.speedMultiplier")
        XCTAssertEqual(VoiceOutputPreferences.speedMultiplier, 1.0)
        XCTAssertEqual(VoiceOutputPreferences.speedSteps, [1.0, 1.25, 1.5, 2.0])
        VoiceOutputPreferences.speedMultiplier = 1.5
        XCTAssertEqual(UserDefaults.standard.object(forKey: "voice.output.speedMultiplier") as? Float, 1.5)
        XCTAssertEqual(VoiceOutputPreferences.speedMultiplier, 1.5)
        UserDefaults.standard.set(Float(1.7), forKey: "voice.output.speedMultiplier")
        XCTAssertEqual(VoiceOutputPreferences.speedMultiplier, 1.0, "off-step values read as 1.0")
        VoiceOutputPreferences.isEnabled = true
        XCTAssertEqual(UserDefaults.standard.object(forKey: "voice.output.readRepliesAloud") as? Bool, true)
        VoiceOutputPreferences.isMuted = true
        XCTAssertEqual(UserDefaults.standard.object(forKey: "voice.output.muted") as? Bool, true)
    }

    /// R10 does not bite the speed steps: each is exact in Float, so a Double
    /// written by the config registry still reads back.
    func testSpeedWrittenAsDoubleReadsBack() {
        UserDefaults.standard.set(Double(1.25), forKey: "voice.output.speedMultiplier")
        XCTAssertEqual(VoiceOutputPreferences.speedMultiplier, 1.25)
    }

    // MARK: Queue (§9.2)

    func testStaticsAndIdleMetrics() {
        XCTAssertEqual(VoiceOutputPlayer.manualOwnerId, "__manual__")
        XCTAssertEqual(VoiceOutputPlayer.maxBatchChars, 220)
        XCTAssertEqual(VoiceOutputPlayer.minBatchChars, 8)
        XCTAssertEqual(VoiceOutputPlayer.synthRetriesSameText, 2)
        XCTAssertEqual(VoiceOutputPlayer.synthRetryBackoff, 0.4)
        XCTAssertEqual(VoiceOutputPlayer.synthSplitChunkChars, 60)
        XCTAssertFalse(player.hasPendingAudio)
        // The window is learned across the process (shared player), so only its clamp is pinned here.
        XCTAssertTrue((8...220).contains(player.recommendedMinChars), "\(player.recommendedMinChars)")
    }

    func testEnqueueWithReadAloudOffDoesNothing() async {
        installGroup()
        VoiceOutputPreferences.isEnabled = false
        player.enqueue("hello there", sessionId: "s1")
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(hits(), [])
        XCTAssertFalse(player.isSynthesizing)
        player.enqueue("   ", sessionId: "s1")
        XCTAssertFalse(player.isPlaying)
    }

    func testPauseLatchesWithoutAPlayer() {
        XCTAssertFalse(player.isPaused)
        player.pause()
        XCTAssertTrue(player.isPaused)
        player.resume()
        XCTAssertFalse(player.isPaused)
        player.resume()
        XCTAssertFalse(player.isPaused, "resume is a no-op when not paused")
        player.pause()
        player.stopAll()
        XCTAssertFalse(player.isPaused, "stopAll clears the latch")
    }

    func testFailOverToSecondModelThenStickToIt() async {
        installGroup()
        VoiceOutputPreferences.isEnabled = true
        AIDataSharingConsent.shared.allow()
        plan.set(["a": 500, "b": 200])
        let tick = player.synthFailureTick
        player.pause()   // keep the audio out of the speaker; synthesis still runs
        player.enqueue("first unit", sessionId: "s1")
        await waitFor { player.activeModelLabel != nil }
        XCTAssertEqual(player.activeModelLabel, "Voice B")
        XCTAssertEqual(hits().filter { $0 == "a" }.count, 3, "initial + 2 retries on A")
        XCTAssertEqual(hits().filter { $0 == "b" }.count, 1)
        XCTAssertEqual(player.synthFailureTick, tick)
        XCTAssertTrue(player.hasPendingAudio, "ready audio waits while paused")

        server?.clear()
        player.enqueue("second unit", sessionId: "s1")
        await waitFor { hits().count >= 1 }
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(hits(), ["b"], "the sticky model goes first")
        let request = lastBody()
        XCTAssertEqual(request?["model"] as? String, "voice-b")
        XCTAssertEqual(request?["input"] as? String, "second unit")
        player.stopAll()
    }

    func testAllCandidatesFailingBumpsTheFailureTick() async {
        installGroup()
        VoiceOutputPreferences.isEnabled = true
        AIDataSharingConsent.shared.allow()
        plan.set(["a": 500, "b": 500])
        let tick = player.synthFailureTick
        player.enqueue("doomed", sessionId: "s1")
        await waitFor(15) { player.synthFailureTick != tick }
        XCTAssertEqual(player.synthFailureTick, tick + 1)
        XCTAssertEqual(hits().count, 6, "three attempts per candidate")
        XCTAssertFalse(player.isPlaying)
        XCTAssertFalse(player.hasPendingAudio)
    }

    func testStopSessionLeavesOtherOwners() async {
        installGroup()
        VoiceOutputPreferences.isEnabled = true
        AIDataSharingConsent.shared.allow()
        plan.set(["a": 200])
        player.pause()
        player.enqueue("from one", sessionId: "one")
        player.enqueue("from two", sessionId: "two")
        await waitFor { hits().count >= 2 }
        try? await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(player.hasPendingAudio)
        player.stopSession("one")
        XCTAssertTrue(player.hasPendingAudio, "session two's unit stays queued")
        player.stopSession("two")
        XCTAssertFalse(player.hasPendingAudio)
    }
}

