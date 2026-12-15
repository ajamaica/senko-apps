import SwiftUI
import XCTest
@testable import Senko

/// The identifiers UI tests and tools drive on the media previews and memory pages,
/// read from the hosted views' accessibility trees.
@MainActor
final class MediaMemoryAccessibilityTests: XCTestCase {
    private var host: ChatScreenHost!

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
    }

    /// SwiftUI builds the tree after the first frames, so this waits for what it expects.
    private func identifiers(in window: UIWindow, expecting wanted: [String]) -> Set<String> {
        var found = Set<String>()
        for _ in 0..<40 {
            found = Set(host.nodes(in: window).map(\.identifier).filter { !$0.isEmpty })
            if Set(wanted).isSubset(of: found) { break }
            host.settle(window, 0.2)
        }
        return found
    }

    private func detail(body: String?, output: String?,
                        save: ((String, String) async throws -> Void)?,
                        revoke: (() async throws -> String)?) -> UIWindow {
        host.host(NavigationStack {
            MemoryInspectorDetail(title: "Note", body: body, output: output, keywords: nil, save: save, revoke: revoke)
        }, settleFor: 0.8)
    }

    func testReadReceiptOffersNoActions() {
        let ids = identifiers(in: detail(body: nil, output: "found", save: nil, revoke: nil), expecting: ["memory.output"])
        XCTAssertTrue(ids.contains("memory.output"), "\(ids.sorted())")
        for id in ["memory.body", "memory.edit", "memory.revoke", "memory.save"] {
            XCTAssertFalse(ids.contains(id), "\(id) in \(ids.sorted())")
        }
    }

    func testWriteReceiptOffersEditAndRevoke() {
        let wanted = ["memory.body", "memory.output", "memory.edit", "memory.revoke"]
        let ids = identifiers(in: detail(body: "note", output: "ok", save: { _, _ in }, revoke: { "gone" }), expecting: wanted)
        for id in wanted { XCTAssertTrue(ids.contains(id), "\(id) in \(ids.sorted())") }
    }

    func testWriteReceiptWithoutTextOffersNeither() {
        let ids = identifiers(in: detail(body: nil, output: "ok", save: nil, revoke: nil), expecting: ["memory.output"])
        XCTAssertFalse(ids.contains("memory.edit"), "\(ids.sorted())")
        XCTAssertFalse(ids.contains("memory.revoke"), "\(ids.sorted())")
    }

    func testImagePreview() {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        let wanted = ["image.canvas", "image.close", "image.copy", "image.save", "image.print", "image.share"]
        let ids = identifiers(in: host.host(ImagePreviewView(image: image), settleFor: 0.8), expecting: wanted)
        for id in wanted {
            XCTAssertTrue(ids.contains(id), "\(id) in \(ids.sorted())")
        }
    }

    func testAudioPreview() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("audio-ids-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = try AudioPreviewFixtures.wave(in: folder, seconds: 1)
        let wanted = ["audio.title", "audio.seek", "audio.elapsed", "audio.duration", "audio.back", "audio.play",
                      "audio.forward", "audio.close", "audio.save", "audio.share", "audio.rate", "audio.minimize",
                      "audio.placeholder"]
        let ids = identifiers(in: host.host(SenkoAudioPreviewView(fileURL: url), settleFor: 1), expecting: wanted)
        GlobalAudioPlayer.shared.stop()
        for id in wanted {
            XCTAssertTrue(ids.contains(id), "\(id) in \(ids.sorted())")
        }
    }
}
