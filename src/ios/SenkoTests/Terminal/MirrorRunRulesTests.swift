import SwiftUI
import XCTest
@testable import Senko

/// TF4 rules beyond the characterization suite: who may end or cancel a run, config writes reaching
/// the selection, what a save may change, and the list the detail page shows.
@MainActor
final class MirrorRunRulesTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var writes: MirrorWriteLog!

    private let tuna = "https://pypi.tuna.tsinghua.edu.cn/simple/"
    private let aliyun = "https://mirrors.aliyun.com/pypi/simple/"

    override func setUp() async throws {
        suite = "MirrorRunRulesTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        writes = MirrorWriteLog()
        MirrorStubProtocol.reset()
        URLProtocol.registerClass(MirrorStubProtocol.self)
    }

    override func tearDown() async throws {
        URLProtocol.unregisterClass(MirrorStubProtocol.self)
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeModel() -> MirrorSpeedTestViewModel {
        MirrorSpeedTestViewModel(defaults: defaults, writer: writes.writer)
    }

    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return XCTFail("timed out waiting") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: Bug 1

    func testACancelledRunDoesNotEndTheRunThatReplacedIt() async throws {
        MirrorStubProtocol.plan = [
            "pypi.org": .ok(ms: 20),
            "registry.npmjs.org": .ok(ms: 600),
            "registry.npmmirror.com": .ok(ms: 600),
            "repo.huaweicloud.com": .ok(ms: 600),
            "mirrors.cloud.tencent.com": .ok(ms: 600),
        ]
        let model = makeModel()
        model.runTest(for: .pip)
        model.runTest(for: .npm)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertTrue(model.isTesting, "the replacing run is still going")
        try await waitUntil { !model.isTesting }
        XCTAssertNotNil(model.results[.npm])
        XCTAssertNil(model.results[.pip], "a cancelled run publishes nothing")
    }

    // MARK: Bug 2

    func testACategoryTestCannotCancelAutoDetect() async throws {
        defaults.set(true, forKey: MirrorSpeedTestViewModel.freshInstallKey)
        MirrorStubProtocol.plan = [
            "pypi.tuna.tsinghua.edu.cn": .ok(ms: 150),
            "pypi.org": .ok(ms: 350),
        ]
        let model = makeModel()
        model.autoDetectOnceIfNeeded()
        model.runTest(for: .npm)
        model.runAllTests()
        try await waitUntil { !model.isTesting }
        XCTAssertEqual(model.selectedMirrorId[.pip], "pip.tuna")
        XCTAssertEqual(model.useCustomMirror[.pip], true)
        XCTAssertEqual(defaults.string(forKey: MirrorCategory.pip.selectedKey), tuna)
        try await waitUntil { self.writes.contents(of: "/etc/pip/pip.conf") != nil }
        XCTAssertEqual(MirrorStubProtocol.seen().count, MirrorEntry.allMirrors.count, "only auto-detect's run went out")
    }

    func testATestRequestWorksAgainOnceAutoDetectHasEnded() async throws {
        defaults.set(true, forKey: MirrorSpeedTestViewModel.freshInstallKey)
        let model = makeModel()
        model.autoDetectOnceIfNeeded()
        try await waitUntil { !model.isTesting }
        let before = MirrorStubProtocol.seen().count
        model.runTest(for: .npm)
        XCTAssertTrue(model.isTesting)
        try await waitUntil { !model.isTesting }
        XCTAssertEqual(MirrorStubProtocol.seen().count, before + MirrorEntry.mirrors(for: .npm).count)
    }

    func testAnOfflineAutoDetectStillConsumesTheFlag() async throws {
        defaults.set(true, forKey: MirrorSpeedTestViewModel.freshInstallKey)
        for mirror in MirrorEntry.allMirrors {
            if let host = URL(string: mirror.testURL)?.host { MirrorStubProtocol.plan[host] = .fail }
        }
        let model = makeModel()
        model.autoDetectOnceIfNeeded()
        XCTAssertNil(defaults.object(forKey: MirrorSpeedTestViewModel.freshInstallKey))
        try await waitUntil { !model.isTesting }
        XCTAssertEqual(MirrorCategory.allCases.map { model.useCustomMirror[$0] }, [false, false, false])
        XCTAssertTrue(writes.isEmpty)
    }

    func testPicksAreOfferedOnlyOutsideAutoDetect() async throws {
        defaults.set(true, forKey: MirrorSpeedTestViewModel.freshInstallKey)
        let model = makeModel()
        XCTAssertFalse(model.isAutoDetecting)
        model.autoDetectOnceIfNeeded()
        XCTAssertTrue(model.isAutoDetecting)
        try await waitUntil { !model.isTesting }
        XCTAssertFalse(model.isAutoDetecting)
    }

    // MARK: Bug 3

    func testAConfigWriteReachesTheNextApply() async throws {
        defaults.set(tuna, forKey: MirrorCategory.pip.selectedKey)
        defaults.set(true, forKey: MirrorCategory.pip.useCustomKey)
        let model = makeModel()

        defaults.set(aliyun, forKey: MirrorCategory.pip.selectedKey)
        model.applyAllActiveMirrors()

        XCTAssertEqual(model.selectedMirrorId[.pip], "pip.aliyun")
        try await waitUntil { self.writes.contents(of: "/etc/pip/pip.conf") != nil }
        XCTAssertTrue(writes.contents(of: "/etc/pip/pip.conf")?.contains("index-url = \(aliyun)\n") == true)
    }

    func testTheNextSaveKeepsAConfigWrite() {
        defaults.set(tuna, forKey: MirrorCategory.pip.selectedKey)
        let model = makeModel()

        defaults.set(aliyun, forKey: MirrorCategory.pip.selectedKey)
        model.setUseCustom(true, for: .pip)

        XCTAssertEqual(defaults.string(forKey: MirrorCategory.pip.selectedKey), aliyun)
        XCTAssertEqual(model.selectedMirrorId[.pip], "pip.aliyun")
    }

    func testTestAllDoesNotReplaceAConfigWrittenSelection() async throws {
        let model = makeModel()
        defaults.set(aliyun, forKey: MirrorCategory.pip.selectedKey)
        MirrorStubProtocol.plan = ["pypi.tuna.tsinghua.edu.cn": .ok(ms: 5)]
        model.runAllTests()
        try await waitUntil { !model.isTesting }
        XCTAssertEqual(defaults.string(forKey: MirrorCategory.pip.selectedKey), aliyun)
        XCTAssertEqual(model.selectedMirrorId[.pip], "pip.aliyun")
    }

    func testAConfigWriteOfAnIdMeansNoSelection() {
        defaults.set(tuna, forKey: MirrorCategory.pip.selectedKey)
        let model = makeModel()
        defaults.set("pip.aliyun", forKey: MirrorCategory.pip.selectedKey)
        model.refreshStoredSelections()
        XCTAssertNil(model.selectedMirror(for: .pip))
    }

    func testAnUnchangedStoredValueLeavesTheSelectionAlone() {
        defaults.set(tuna, forKey: MirrorCategory.pip.selectedKey)
        let model = makeModel()
        model.selectedMirrorId[.pip] = "pip.aliyun"
        model.refreshStoredSelections()
        XCTAssertEqual(model.selectedMirrorId[.pip], "pip.aliyun")
    }

    // MARK: Stored keys

    func testAURLFromAnotherCategoryIsNoSelection() {
        defaults.set(MirrorEntry.mirrors(for: .npm)[1].baseURL, forKey: MirrorCategory.pip.selectedKey)
        XCTAssertNil(makeModel().selectedMirrorId[.pip])
    }

    func testCustomLoadsForEveryCategory() {
        XCTAssertEqual(Set(makeModel().useCustomMirror.keys), Set(MirrorCategory.allCases))
    }

    func testSavingNeverRemovesASelectionKey() {
        defaults.set("not a url", forKey: MirrorCategory.pip.selectedKey)
        let model = makeModel()
        XCTAssertNil(model.selectedMirror(for: .pip))
        model.setUseCustom(true, for: .pip)
        XCTAssertEqual(defaults.string(forKey: MirrorCategory.pip.selectedKey), "not a url")
        XCTAssertTrue(writes.isEmpty, "nothing is active")
    }

    // MARK: Detail list

    func testRowsAreTheCatalogUntilThereAreResults() throws {
        let model = makeModel()
        XCTAssertFalse(model.hasResults(for: .npm))
        XCTAssertEqual(model.rows(for: .npm).map(\.mirror), MirrorEntry.mirrors(for: .npm))

        model.results[.npm] = []
        XCTAssertFalse(model.hasResults(for: .npm))

        let fastest = try XCTUnwrap(MirrorEntry.mirrors(for: .npm).last)
        model.results[.npm] = [MirrorTestResult(mirror: fastest, latencyMs: 12, error: nil)]
        XCTAssertTrue(model.hasResults(for: .npm))
        XCTAssertEqual(model.rows(for: .npm).map(\.mirror), [fastest])
    }

    func testTestAllResultsReachEveryCategorysRows() async throws {
        MirrorStubProtocol.plan = ["registry.npmmirror.com": .ok(ms: 5)]
        let model = makeModel()
        model.runAllTests()
        try await waitUntil { !model.isTesting }
        XCTAssertEqual(model.rows(for: .npm).first?.latencyMs.map { $0 >= 5 }, true)
        XCTAssertEqual(model.rows(for: .npm).first?.mirror.id, "npm.npmmirror")
    }

    func testTestAllClearsResultsWhenItStarts() throws {
        let model = makeModel()
        let entry = try XCTUnwrap(MirrorEntry.mirrors(for: .pip).first)
        model.results[.pip] = [MirrorTestResult(mirror: entry, latencyMs: 1, error: nil)]
        model.runAllTests()
        XCTAssertTrue(model.results.isEmpty)
    }

    func testACategoryTestKeepsOldResultsUntilItFinishes() async throws {
        MirrorStubProtocol.plan = ["registry.npmmirror.com": .ok(ms: 5)]
        let model = makeModel()
        let entry = try XCTUnwrap(MirrorEntry.mirrors(for: .npm).first)
        let old = [MirrorTestResult(mirror: entry, latencyMs: 1, error: nil)]
        model.results[.npm] = old
        model.runTest(for: .npm)
        XCTAssertEqual(model.results[.npm], old)
        try await waitUntil { !model.isTesting }
        XCTAssertNotEqual(model.results[.npm], old)
    }

    func testProgressIsLeftAtOneAfterARun() async throws {
        let model = makeModel()
        model.runTest(for: .npm)
        try await waitUntil { !model.isTesting }
        XCTAssertEqual(model.testProgress, 1)
    }

    // MARK: Guest files

    nonisolated private static let guestFile = "/root/mirror-run-rules.conf"

    private func withGuestFile(_ body: @escaping @Sendable (String, MirrorConfigWriter) throws -> Void) async throws {
        try await Task.detached {
            try SandboxKernel.shared.boot()
            let path = Self.guestFile
            defer { _ = try? RuntimeBrowserFiles.command("rm -f -- \(path) \(path).bak") }
            _ = try RuntimeBrowserFiles.command("rm -f -- \(path) \(path).bak; printf original > \(path)")
            try body(path, .live)
        }.value
    }

    func testTheBackupIsTakenOnceAndRestoringKeepsIt() async throws {
        try await withGuestFile { path, writer in
            try writer.write(path, "first")
            try writer.write(path, "second")
            XCTAssertEqual(try GuestConfigGuard.read(path), "second")
            XCTAssertEqual(try GuestConfigGuard.read(path + ".bak"), "original")
            try writer.restoreFile(path)
            XCTAssertEqual(try GuestConfigGuard.read(path), "original")
            XCTAssertEqual(try GuestConfigGuard.read(path + ".bak"), "original")
        }
    }

    func testABackupLinkWithAMissingTargetIsNotWrittenThrough() async throws {
        try await withGuestFile { path, writer in
            _ = try RuntimeBrowserFiles.command("ln -s /root/mirror-run-rules-missing \(path).bak")
            try writer.write(path, "first")
            XCTAssertEqual(try GuestConfigGuard.read(path), "first")
            let mode = try SandboxKernel.shared.withFiles { try $0.stat(path + ".bak", follow: false).mode }
            XCTAssertEqual(mode & 0o170000, 0o120000, "the link stays a link")
        }
    }

    func testRestoreWithoutABackupLeavesTheFile() async throws {
        try await withGuestFile { path, writer in
            try writer.restoreFile(path)
            XCTAssertEqual(try GuestConfigGuard.read(path), "original")
        }
    }

    // MARK: Presentation

    func testLatencyBands() {
        XCTAssertEqual(MirrorLatencyBand(ms: 199), .fast)
        XCTAssertEqual(MirrorLatencyBand(ms: 200), .moderate)
        XCTAssertEqual(MirrorLatencyBand(ms: 499), .moderate)
        XCTAssertEqual(MirrorLatencyBand(ms: 500), .slow)
    }

    func testCategoryIcons() {
        XCTAssertEqual(MirrorCategory.allCases.map(\.symbol), ["mountain.2", "shippingbox", "cube"])
    }

    func testTheSectionRendersInsideAHostForm() {
        let host = UIHostingController(rootView: NavigationStack {
            Form { MirrorsSectionView().listRowBackground(SenkoColor.surface) }
        })
        host.view.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        host.view.layoutIfNeeded()
        XCTAssertGreaterThan(host.sizeThatFits(in: CGSize(width: 390, height: 600)).height, 0)
    }
}

/// Records what the view model asks to write.
private final class MirrorWriteLog: @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: String] = [:]

    var isEmpty: Bool { lock.withLock { files.isEmpty } }
    func contents(of path: String) -> String? { lock.withLock { files[path] } }

    var writer: MirrorConfigWriter {
        MirrorConfigWriter(
            write: { [self] path, contents in lock.withLock { files[path] = contents } },
            restoreFile: { _ in })
    }
}
