import XCTest
import UIKit
import WebKit
import ObjectiveC
import CryptoKit
@testable import Senko

@MainActor final class ConversationTakeoverBoundaryTests: XCTestCase {
    func testTakeoverResumptionRecordsTheCapturedImage() async throws {
        let h = AgentLoopHarness()
        await h.start()
        let vm = h.vm!
        _ = vm.browserTabPool.ensureDefaultTab()
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        typealias Callback = @convention(block) (UIImage?, NSError?) -> Void
        let selector = #selector(WKWebView.takeSnapshot(with:completionHandler:))
        let method = try XCTUnwrap(class_getInstanceMethod(WKWebView.self, selector))
        let original = method_getImplementation(method)
        let block: @convention(block) (AnyObject, WKSnapshotConfiguration?, Callback) -> Void = { _, _, done in done(picture, nil) }
        let replacement = imp_implementationWithBlock(block)
        method_setImplementation(method, replacement)
        defer { method_setImplementation(method, original); imp_removeBlock(replacement) }
        vm.browserTakeoverActive = true
        let turn = Task { await vm.waitIfBrowserTakeover() }
        let parked = await h.waitUntil { vm.takeoverContinuation != nil }
        XCTAssertTrue(parked)
        vm.resumeFromBrowserTakeover()
        await turn.value
        XCTAssertFalse(vm.browserTakeoverActive)
        XCTAssertNil(vm.takeoverContinuation)
        let parts = vm.agentHistory.last?.parts ?? []
        var output: [[String: Any]] = []
        for part in parts {
            switch part {
            case .text(let text): output.append(["type": "text", "text": text])
            case .imageData(let data, let mime, let path):
                let file = path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
                let normalized = file.replacingOccurrences(of: #"takeover_\d+"#, with: "takeover_<seconds>", options: .regularExpression)
                output.append(["type": "image", "mime": mime, "file": normalized,
                    "pathPrefix": path.map { String($0.dropLast(file.count)) } ?? "",
                    "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
                    "saved": FileManager.default.fileExists(atPath: AIChatViewModel.senkoBrowserPersistentDir(for: h.sid).appendingPathComponent(file).path)])
            default: output.append(["type": "unexpected"])
            }
        }
        vm.browserTakeoverActive = true
        let mid = Task { await vm.waitForMidActionTakeover() }
        let midParked = await h.waitUntil { vm.midActionTakeoverContinuation != nil }
        XCTAssertTrue(midParked)
        vm.resumeFromBrowserTakeover()
        let captured = await mid.value
        XCTAssertNotNil(captured)
        XCTAssertNil(vm.midActionTakeoverContinuation)
        XCTAssertNil(vm.takeoverTimeoutTask)
        vm.resumeFromBrowserTakeover()
        let record: [String: Any] = ["parts": output, "role": vm.agentHistory.last.map { String(describing: $0.role) } ?? "nil",
            "midSuccess": captured?.success ?? false, "midHasImage": captured?.base64Image != nil,
            "midHasPath": captured?.imageFilePath != nil, "active": vm.browserTakeoverActive]
        let bytes = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        print("TAKEOVER_BOUNDARY_JSON " + bytes.base64EncodedString() + " END_RECORD")
        print("TAKEOVER_BOUNDARY_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "abc62ab90ee8e05ab44cb605b8c457ecaf1d32546137bd98720b32f058645951", "Frozen original takeover result")
        await h.stop()
    }
}
