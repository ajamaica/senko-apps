import XCTest
@testable import Senko

/// Chat spec part E (§E.10, §E.16, test gaps E.24 20–26, 31–33): the global
/// audio player (state and silent-audio keep-alive balance) and the usage
/// page's grouping, attribution keys, order and averages.
@MainActor
final class ChatMediaUsageCharacterizationTests: XCTestCase {
    private typealias G = ProviderGraph
    private let fx = SharedSessionFixture()
    private var swap: SharedProviderConfigSwap?
    private var folder: URL!

    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("char-media-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        GlobalAudioPlayer.shared.stop()
    }

    override func tearDown() async throws {
        GlobalAudioPlayer.shared.stop()
        try? FileManager.default.removeItem(at: folder)
        await fx.cleanUp()
        swap?.restore()
        swap = nil
    }

    private var suspendCount: Int { BackgroundKeepAliveManager.shared.silentAudioSuspendCount }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    }

    // MARK: - Audio player

    func testPlayLoadsAndStopResetsWithBalancedKeepAlive() async throws {
        let player = GlobalAudioPlayer.shared
        let before = suspendCount
        let wave = try AudioPreviewFixtures.wave(in: folder, seconds: 20)
        player.play(url: wave)
        await waitUntil { player.isLoaded }
        XCTAssertTrue(player.isLoaded)
        XCTAssertTrue(player.isPlaying)
        XCTAssertGreaterThan(player.duration, 0)
        XCTAssertEqual(player.fileName, wave.deletingPathExtension().lastPathComponent)
        XCTAssertEqual(suspendCount, before + 1)

        player.showFullPreview = true
        player.stop()
        XCTAssertFalse(player.isLoaded)
        XCTAssertFalse(player.isPlaying)
        XCTAssertNil(player.activeFileURL)
        XCTAssertEqual(player.fileName, "")
        XCTAssertEqual(player.currentTime, 0)
        XCTAssertEqual(player.duration, 0)
        XCTAssertFalse(player.showFullPreview)
        XCTAssertEqual(suspendCount, before)
    }

    func testASecondFileReplacesTheFirstWithOneNetSuspend() async throws {
        let player = GlobalAudioPlayer.shared
        let before = suspendCount
        let first = try AudioPreviewFixtures.wave(in: folder, seconds: 20)
        let secondFolder = folder.appendingPathComponent("b", isDirectory: true)
        try FileManager.default.createDirectory(at: secondFolder, withIntermediateDirectories: true)
        let second = try AudioPreviewFixtures.wave(in: secondFolder, seconds: 10)
        player.play(url: first)
        await waitUntil { player.isLoaded }
        player.play(url: second)
        await waitUntil { player.activeFileURL == second }
        XCTAssertEqual(player.activeFileURL, second)
        XCTAssertEqual(suspendCount, before + 1, "net one suspend, not two")
        player.stop()
        XCTAssertEqual(suspendCount, before)
    }

    func testAnUnreadableFilePublishesNothingAndRebalances() async throws {
        let player = GlobalAudioPlayer.shared
        let before = suspendCount
        let junk = folder.appendingPathComponent("junk.mp3")
        try Data("not audio".utf8).write(to: junk)
        player.play(url: junk)
        await waitUntil { self.suspendCount == before }
        XCTAssertEqual(suspendCount, before)
        XCTAssertFalse(player.isLoaded)
        XCTAssertNil(player.activeFileURL)
    }

    func testSkipClampsAndRateSurvivesPause() async throws {
        let player = GlobalAudioPlayer.shared
        let wave = try AudioPreviewFixtures.wave(in: folder, seconds: 20)
        player.play(url: wave)
        await waitUntil { player.isLoaded }
        player.togglePlayPause()
        XCTAssertFalse(player.isPlaying)
        player.seek(to: 3)
        player.skip(by: -10)
        XCTAssertEqual(player.currentTime, 0)
        player.seek(to: player.duration - 1)
        player.skip(by: 10)
        XCTAssertEqual(player.currentTime, player.duration)

        player.setRate(1.5)
        XCTAssertEqual(player.rate, 1.5)
        player.togglePlayPause()
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.rate, 1.5)
    }

    func testSameURLAfterTheEndRestartsFromZero() async throws {
        let player = GlobalAudioPlayer.shared
        let wave = try AudioPreviewFixtures.wave(in: folder, seconds: 20)
        player.play(url: wave)
        await waitUntil { player.isLoaded }
        player.togglePlayPause()
        player.seek(to: player.duration)
        player.play(url: wave)
        XCTAssertTrue(player.isPlaying)
        XCTAssertLessThan(player.currentTime, 1)
    }

    // MARK: - Usage grouping

    private func usageRow(_ sid: String, model: String?, providerType: String? = nil, display: String? = nil,
                          tokens: Int, at time: Date) -> RawMessage {
        var row = SessionRows.assistant(sid, "a", at: time.timeIntervalSince1970)
        row.tokenUsage = StoredTokenUsage(inputTokens: tokens, outputTokens: 0, cacheCreationTokens: 0, cacheReadTokens: 0)
        if let model {
            row.modelId = model
            row.modelDisplayName = display ?? model
            row.providerType = providerType
        }
        return row
    }

    func testGroupingKeysOrderAndAverages() async throws {
        let apple = G.instance("Apple")
        let measured = "char-usage-\(UUID().uuidString.prefix(6))"
        let small = "char-small-\(UUID().uuidString.prefix(6))"
        let entries = [G.entry(apple, model: measured), G.entry(apple, model: small)]
        swap = SharedProviderConfigSwap(G.config(instances: [apple], entries: entries))

        let s1 = await fx.makeSession(modelId: measured)
        let s2 = await fx.makeSession(modelId: small)
        let day1 = Date(timeIntervalSinceNow: -2 * 86_400), day2 = Date(timeIntervalSinceNow: -86_400)
        let removed = "char-gone-\(UUID().uuidString.prefix(6))"
        await fx.append([
            usageRow(s1, model: measured, tokens: 100, at: day1),
            usageRow(s1, model: measured, tokens: 100, at: day1),
            usageRow(s1, model: measured, tokens: 100, at: day2),
            usageRow(s1, model: nil, tokens: 7, at: day2),               // estimated from the session model
            usageRow(s2, model: small, tokens: 5, at: day2),
            usageRow(s2, model: removed, providerType: "anthropic", display: "Gone Model", tokens: 9, at: day2),
        ])

        let vm = UsageStatsViewModel()
        await vm.load()
        let rows = vm.providers.flatMap { g in g.models.map { (g.id, $0) } }
        let mine = rows.filter { [measured, small, removed].contains($0.1.modelId) }
        let keys = mine.map { "\($0.0)|\($0.1.rowKey)" }
        let appleGroup = ProviderType.apple.displayName
        XCTAssertTrue(keys.contains("\(appleGroup)|\(measured)#measured"), "\(keys)")
        XCTAssertTrue(keys.contains("\(appleGroup)|\(measured)#estimated"), "estimated rows keep their own bucket: \(keys)")
        XCTAssertTrue(keys.contains("\(ProviderType.anthropic.displayName)|\(removed)#measuredRemoved"), "\(keys)")

        let gone = try XCTUnwrap(mine.first { $0.1.modelId == removed }?.1)
        XCTAssertEqual(gone.displayName, "Gone Model")
        XCTAssertNotNil(gone.attributionCaveat)

        let stats = try XCTUnwrap(mine.first { $0.1.rowKey == "\(measured)#measured" }?.1)
        XCTAssertEqual(stats.totalTokens, 300)
        XCTAssertEqual(stats.dailyAvgTokens, 150, "3 records over 2 days")
        XCTAssertEqual(stats.sessionAvgTokens, 300)
        XCTAssertNil(stats.attributionCaveat)

        // Within a group, models are ordered by total, descending.
        let group = try XCTUnwrap(vm.providers.first { $0.id == appleGroup })
        XCTAssertEqual(group.models.map(\.totalTokens), group.models.map(\.totalTokens).sorted(by: >))
        // Groups follow ProviderType order, then the leftovers.
        let order = ProviderType.allCases.map(\.displayName)
        let known = vm.providers.map(\.id).filter(order.contains)
        XCTAssertEqual(known, order.filter(known.contains))
        if let other = vm.providers.firstIndex(where: { !order.contains($0.id) }) {
            XCTAssertTrue(vm.providers[other...].allSatisfy { !order.contains($0.id) }, "leftovers come last")
        }
    }

    func testSenkoDefaultGroupsAsSenko() async {
        swap = SharedProviderConfigSwap(G.config(instances: [], entries: []))
        let sid = await fx.makeSession(modelId: "senko-default")
        await fx.append([usageRow(sid, model: "senko-default", tokens: 3, at: Date())])
        let vm = UsageStatsViewModel()
        await vm.load()
        XCTAssertTrue(vm.providers.first { $0.id == "Senko" }?.models.contains { $0.modelId == "senko-default" } ?? false,
                      "\(vm.providers.map(\.id))")
    }
}
