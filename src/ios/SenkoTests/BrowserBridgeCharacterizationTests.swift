import Darwin
import Foundation
import UIKit
import WebKit
import XCTest
@testable import Senko

private final class BrowserBridgeObservation: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [(Data, Bool, Bool)] = []
    func append(_ value: NSDictionary, caller: UInt32) {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data()
        lock.lock(); defer { lock.unlock() }
        replies.append((data, Thread.isMainThread, pthread_mach_thread_np(pthread_self()) == caller))
    }
    var values: [(Data, Bool, Bool)] { lock.lock(); defer { lock.unlock() }; return replies }
}

@MainActor final class BrowserBridgeCharacterizationTests: XCTestCase {
    private var fixture: SharedSessionFixture!
    private var mounted: String?
    private var savedMounted: String?
    private var sentinelData: Data?
    private var temporaryImages: [URL] = []
    private var sentinelFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoChat/browser_tabs/__unmounted__.json")
    }
    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        fixture = SharedSessionFixture()
        savedMounted = ExecutionCoordinator.mountedSessionIdSnapshot
        sentinelData = try? Data(contentsOf: sentinelFile)
        BrowserUseOffloadBridge.releasePool(forSession: "__unmounted__")
        await Task.yield()
        BrowserTabPool.deletePersistedData(for: "__unmounted__")
        let reset = await fixture.makeSession()
        await ExecutionCoordinator.shared.mountForSession(reset)
        await ExecutionCoordinator.shared.sessionDidTerminate(sessionId: reset)
    }
    override func tearDown() async throws {
        if let mounted { await ExecutionCoordinator.shared.sessionDidTerminate(sessionId: mounted) }
        for id in fixture.sessionIds {
            BrowserUseOffloadBridge.releasePool(forSession: id)
            ViewModelCache.shared.remove(sessionId: id)
            BrowserTabPool.deletePersistedData(for: id)
            try? FileManager.default.removeItem(at: AIChatViewModel.senkoBrowserPersistentDir(for: id))
        }
        BrowserUseOffloadBridge.releasePool(forSession: "__unmounted__")
        await Task.yield()
        BrowserTabPool.deletePersistedData(for: "__unmounted__")
        if let sentinelData {
            try FileManager.default.createDirectory(at: sentinelFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try sentinelData.write(to: sentinelFile)
        }
        for url in temporaryImages { try? FileManager.default.removeItem(at: url) }
        temporaryImages = []
        await fixture.cleanUp()
        if let savedMounted { await ExecutionCoordinator.shared.mountForSession(savedMounted) }
        fixture = nil; mounted = nil; savedMounted = nil; sentinelData = nil
    }
    private func mountNew() async -> String {
        let id = await fixture.makeSession()
        mounted = id
        await ExecutionCoordinator.shared.mountForSession(id)
        return id
    }
    private func run(_ json: String, base64: Bool = false, validInput: Bool = true) async throws -> [String: Any] {
        let done = expectation(description: "browser bridge completion")
        done.assertForOverFulfill = true
        let observation = BrowserBridgeObservation()
        await Task.detached {
            let thread = pthread_mach_thread_np(pthread_self())
            BrowserUseOffloadBridge.execute(withJson: json, withBase64: base64) { value in
                observation.append(value.jsonObject as NSDictionary, caller: thread)
                done.fulfill()
            }
        }.value
        await fulfillment(of: [done], timeout: 60)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let replies = observation.values
        XCTAssertEqual(replies.count, 1)
        let reply = try XCTUnwrap(replies.first)
        XCTAssertEqual(reply.1, validInput, "Parsed actions complete on main; parse errors complete inline")
        XCTAssertEqual(reply.2, !validInput)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: reply.0) as? [String: Any])
    }
    /// A blank tab that never drew, outside any window, can give WebKit's snapshot nothing (or nothing in time) on a slow
    /// host. Give the new tab a rendered page in a window first, as BrowserFixturePage does.
    @MainActor
    private func loadFixturePage() async throws {
        let view = try XCTUnwrap(BrowserTabPool.debugInstance?.activeManager?.webView)
        if view.window == nil, let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first {
            window.insertSubview(view, at: 0)
            addTeardownBlock { @MainActor in view.removeFromSuperview() }
        }
        view.loadHTMLString("<body style='margin:0;background:#fff'>shot</body>", baseURL: BrowserFixturePage.baseURL)
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
            if !view.isLoading, (try? await view.evaluateJavaScript("document.readyState")) as? String == "complete" { return }
        }
        XCTFail("fixture page did not load")
    }

    func testParseFailuresAreExactAndCompleteOnTheCallingThread() async throws {
        for input in ["not json", "{}", "[]", #"{"action":"fly"}"#] {
            let result = try await run(input, validInput: false)
            XCTAssertEqual(result as NSDictionary, ["text": "Error: Invalid browser_use input. Required: 'action' parameter.", "success": false] as NSDictionary)
        }
    }
    func testDeletedSessionCannotCreateAFallbackPool() async throws {
        let id = "browser-bridge-missing-" + UUID().uuidString
        mounted = id
        await ExecutionCoordinator.shared.mountForSession(id)
        let result = try await run(#"{"action":"list_tabs"}"#)
        XCTAssertEqual(result as NSDictionary, ["text": "Error: session \(id) no longer exists — cannot run browser_use.", "success": false] as NSDictionary)
    }
    func testUnmountedSentinelListHasOnlyTheResultKeys() async throws {
        let result = try await run(#"{"action":"list_tabs"}"#)
        XCTAssertEqual(result["success"] as? Bool, true)
        XCTAssertEqual(result["text"] as? String, "No tabs open.")
        XCTAssertTrue(Set(result.keys).isSubset(of: ["text", "success", "page_url"]))
    }
    func testFallbackPoolIsReusedAndReleaseCreatesANewPool() async throws {
        let id = await mountNew()
        let created = try await run(#"{"action":"new_tab"}"#)
        XCTAssertEqual(created["success"] as? Bool, true)
        let first = try XCTUnwrap(BrowserTabPool.debugInstance)
        XCTAssertEqual(first.sessionId, id)
        let listed = try await run(#"{"action":"list_tabs"}"#)
        XCTAssertTrue((listed["text"] as? String)?.contains("Tab 0:") == true)
        XCTAssertTrue(BrowserTabPool.debugInstance === first)
        BrowserUseOffloadBridge.releasePool(forSession: id)
        BrowserUseOffloadBridge.releasePool(forSession: "no-such-pool")
        await Task.yield()
        _ = try await run(#"{"action":"list_tabs"}"#)
        XCTAssertFalse(BrowserTabPool.debugInstance === first)
    }
    func testLiveViewModelPoolWinsOverAnExistingFallback() async throws {
        let id = await mountNew()
        _ = try await run(#"{"action":"new_tab"}"#)
        let fallback = try XCTUnwrap(BrowserTabPool.debugInstance)
        let vm = ViewModelCache.shared.getOrCreate(for: id).vm
        let count = vm.browserTabPool.tabs.count
        let result = try await run(#"{"action":"new_tab"}"#)
        XCTAssertEqual(result["success"] as? Bool, true)
        XCTAssertFalse(vm.browserTabPool === fallback)
        XCTAssertEqual(vm.browserTabPool.tabs.count, count + 1)
        XCTAssertEqual(fallback.tabs.count, 1)
    }
    func testLiveViewModelReleasesTheFallbackPool() async throws {
        let id = await mountNew()
        _ = try await run(#"{"action":"new_tab"}"#)
        weak var fallback = BrowserTabPool.debugInstance
        XCTAssertNotNil(fallback)
        let vm = ViewModelCache.shared.getOrCreate(for: id).vm
        _ = try await run(#"{"action":"list_tabs"}"#)
        let deadline = Date().addingTimeInterval(5)
        while fallback != nil && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNil(fallback, "Opening the chat must release fallback ownership")
        XCTAssertEqual(vm.browserTabPool.sessionId, id)
    }
    /// Final fix wave (minor 6): a shell action run on a chat's borrowed Home pool records the tab it took, so the tab is
    /// given back with the pool instead of reading "Senko is browsing" for the grace period.
    func testShellActionOnBorrowedPoolIsRecorded() async throws {
        let id = await mountNew()
        let vm = ViewModelCache.shared.getOrCreate(for: id).vm
        let borrowed = BrowserTabPool()
        defer { for t in borrowed.tabs { _ = borrowed.closeTab(id: t.id) } }
        borrowed.createTab(id: 0, inUse: false, restore: false)
        borrowed.selectedTabId = 0
        vm.borrowBrowserPool(borrowed)
        _ = try await run(#"{"action":"get_page_info"}"#)
        XCTAssertEqual(borrowed.tab(0)?.inUse, true, "the shell action ran on the borrowed pool")
        XCTAssertEqual(vm.borrowedHeldTabIds, [0], "and the chat recorded the tab it took")
        vm.returnBrowserPool(borrowed)
        XCTAssertEqual(borrowed.tab(0)?.inUse, false, "returning the pool gave the tab back")
    }

    func testShellActionIsRefusedWhileThePersonHasTheBrowser() async throws {
        let id = await mountNew()
        let vm = ViewModelCache.shared.getOrCreate(for: id).vm
        vm.browserTakeoverActive = true
        let refused = try await run(#"{"action":"new_tab"}"#)
        XCTAssertEqual(refused["success"] as? Bool, false)
        XCTAssertTrue((refused["text"] as? String ?? "").contains("was not run"))
        XCTAssertTrue(vm.browserTabPool.tabs.isEmpty)
        vm.browserTabPool.noteCheckoutTap()
        let paying = try await run(#"{"action":"new_tab"}"#)
        XCTAssertEqual(paying["success"] as? Bool, false)
        XCTAssertEqual(paying["text"] as? String, CheckoutHold.notRun)
        vm.browserTabPool.endCheckoutHold(answering: vm.browserTabPool.checkoutTap)
        vm.resumeFromBrowserTakeover()
        let allowed = try await run(#"{"action":"new_tab"}"#)
        XCTAssertEqual(allowed["success"] as? Bool, true)
    }

    /// The Home browser's tabs, held by a tap in another chat.
    func testShellActionOnAHeldHomePoolIsRefused() async throws {
        let id = await mountNew()
        let vm = ViewModelCache.shared.getOrCreate(for: id).vm
        let home = BrowserTabPool(), payer = AIChatViewModel()
        defer { for t in home.tabs { _ = home.closeTab(id: t.id) } }
        payer.borrowBrowserPool(home)
        payer.showCheckout(try XCTUnwrap(URL(string: "https://shop.example.com/checkout")))
        payer.returnBrowserPool(home)
        vm.borrowBrowserPool(home)
        let refused = try await run(#"{"action":"get_page_info"}"#)
        XCTAssertEqual(refused["success"] as? Bool, false)
        XCTAssertEqual(refused["text"] as? String, CheckoutHold.notRun)
        vm.returnBrowserPool(home)
        let own = try await run(#"{"action":"new_tab"}"#)
        XCTAssertEqual(own["success"] as? Bool, true, "its own tabs are free")
    }

    func testPoolFailureTextIsPassedThrough() async throws {
        _ = await mountNew()
        let result = try await run(#"{"action":"close_tab","tab_id":99}"#)
        XCTAssertEqual(result["success"] as? Bool, false)
        XCTAssertEqual(result["text"] as? String, "Error: No tab with id 99")
    }
    func testSentinelScreenshotsUseHostPathsAndBase64IsOptIn() async throws {
        let created = try await run(#"{"action":"new_tab"}"#)
        XCTAssertEqual(created["success"] as? Bool, true)
        try await loadFixturePage()
        for include in [false, true] {
            let result = try await run(#"{"action":"screenshot"}"#, base64: include)
            XCTAssertEqual(result["success"] as? Bool, true, result["text"] as? String ?? "")
            let path = try XCTUnwrap(result["image_path"] as? String)
            XCTAssertTrue(path.hasPrefix("/")); XCTAssertTrue(FileManager.default.fileExists(atPath: path))
            temporaryImages.append(URL(fileURLWithPath: path))
            XCTAssertNil(result["senko_url"])
            if include {
                let encoded = try XCTUnwrap(result["image_base64"] as? String)
                XCTAssertEqual(Array(try XCTUnwrap(Data(base64Encoded: encoded)).prefix(2)), [0xff, 0xd8])
            } else { XCTAssertNil(result["image_base64"]) }
        }
    }
    func testStoredSessionScreenshotUsesMillisecondGuestPathAndSenkoURL() async throws {
        let id = await mountNew()
        let created = try await run(#"{"action":"new_tab"}"#)
        XCTAssertEqual(created["success"] as? Bool, true)
        try await loadFixturePage()
        let result = try await run(#"{"action":"screenshot"}"#)
        XCTAssertEqual(result["success"] as? Bool, true, result["text"] as? String ?? "")
        let path = try XCTUnwrap(result["image_path"] as? String)
        XCTAssertNotNil(path.range(of: #"^/var/senko/browser/screenshot_[0-9]{13}\.jpg$"#, options: .regularExpression))
        let name = (path as NSString).lastPathComponent
        XCTAssertEqual(result["senko_url"] as? String, "senko://browser/" + name)
        let bytes = try Data(contentsOf: AIChatViewModel.senkoBrowserPersistentDir(for: id).appendingPathComponent(name))
        XCTAssertEqual(Array(bytes.prefix(2)), [0xff, 0xd8])
        XCTAssertNil(result["image_base64"])
    }
}
