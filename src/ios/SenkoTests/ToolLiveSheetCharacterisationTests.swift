import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The live tool sheet and the floating tool bar, hosted in a window for every
/// tool kind and state, with their accessibility trees compared against
/// transcripts recorded before the chat-core PR 8 rewrite (see
/// ChatScreenTestSupport for recording and the environment fallback).
@MainActor
final class ToolLiveSheetCharacterisationTests: XCTestCase {
    private var host: ChatScreenHost!
    private var scratch: URL!

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("chat8-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        UserDefaults.standard.removeObject(forKey: "toolPreviewEnabled")
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        try? FileManager.default.removeItem(at: scratch)
    }

    // MARK: Fixtures

    private func block(_ kind: AssistantBlockKind, _ content: String, _ status: ToolBlockStatus?,
                       args: [String: Any]? = nil, id: String? = nil) -> AssistantBlock {
        let b = AssistantBlock(kind: kind, content: content, toolStatus: status, toolUseId: id)
        if let args, let data = try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys]) {
            b.toolInputArgs = String(data: data, encoding: .utf8)
        }
        return b
    }

    /// A small opaque PNG at a temporary path.
    private func png(_ name: String, size: CGSize = CGSize(width: 64, height: 40), color: UIColor = .systemTeal) -> URL {
        let url = scratch.appendingPathComponent(name)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 4, y: 4, width: size.width / 3, height: size.height / 3))
        }
        try? image.pngData()?.write(to: url)
        return url
    }

    private static func lines(_ n: Int, prefix: String = "line") -> String {
        (1...n).map { "\(prefix) \($0)" }.joined(separator: "\n")
    }

    private static let messyOutput = "\u{1B}[32mgreen\u{1B}[0m ok\r\nsee https://example.com/docs, and github.com/foo\n"
        + "tab\there \u{07}bell \u{1B}]0;title\u{07}after osc\n" + String(repeating: "x", count: 2105) + "\nend"

    private var transcript = ""

    private func sheet(_ blocks: [AssistantBlock], at index: Int = 0, snapshots: [ToolSnapshotItem] = [],
                       docked: Bool = false) -> some View {
        ToolLiveSheet(toolBlocks: blocks, initialIdx: index, toolSnapshots: snapshots, browserPool: nil,
                      onClose: docked ? {} : nil, isDocked: docked)
    }

    /// Hosts a sheet state, records its tree under `name` and renders it.
    /// Recording walks the tree until it stops changing, so the settle before
    /// it only has to cover the first layout.
    @discardableResult
    private func capture<V: View>(_ name: String, _ view: V, width: CGFloat = 390, height: CGFloat = 844,
                                  settle: TimeInterval = 0.2) -> UIWindow {
        let window = host.host(view, width: width, height: height, settleFor: settle)
        record(name, window)
        host.shoot("tool-\(name)", window)
        return window
    }

    private func record(_ name: String, _ window: UIWindow) {
        transcript += "## \(name)\n" + host.dump(window) + "\n"
    }

    private func check(_ name: String, _ expected: String) {
        let window = host.windows.first ?? UIWindow()
        ChatGolden.check(name, transcript, expected, fingerprint: ChatScreenHost.fingerprint(window: window),
                         recorded: ChatScreenGoldens.toolFingerprint)
    }

    // MARK: Shell

    func testShellStates() {
        let live = block(.shellTool(command: "make build"), Self.messyOutput, .running, id: "tu-live")
        live.toolSummary = "Build the project\nwith make"
        capture("shell-live", sheet([live]))
        let done = block(.shellTool(command: "seq 1000"), Self.lines(1000), .success, id: "tu-done")
        done.toolDuration = 2.4
        capture("shell-done-1000-lines", sheet([done]))
        let empty = block(.shellTool(command: ""), "", .failed(message: "boom"), id: "tu-empty")
        empty.toolDuration = 75
        capture("shell-failed-empty", sheet([empty]))
        let snap = block(.shellTool(command: "ls -la"), "full output", .success, id: "tu-snap")
        let item = ToolSnapshotItem(id: "tu-snap", toolName: "shell_execute",
                                    snapshot: ToolSnapshot(type: .text, text: "$ ls -la\n" + Self.lines(45, prefix: "file"),
                                                           mediaRef: nil, duration: 0.42),
                                    mediaResolver: { _ in URL(fileURLWithPath: "/dev/null") })
        capture("shell-snapshot", sheet([snap], snapshots: [item]))
        capture("shell-docked-live", sheet([live], docked: true), width: 520, height: 700)
        check("toolShell", ChatScreenGoldens.toolShell)
    }

    func testShellLazyRevealGrowsOnLoadMore() {
        let done = block(.shellTool(command: "seq 1000"), Self.lines(1000), .success, id: "tu-done")
        let window = capture("lazy-initial", sheet([done]), settle: 0.8)
        let more = host.nodes(in: window).first { $0.label.hasPrefix("Load more") }
        transcript += "load-more-label: \(more?.label ?? "none")\n"
        if more != nil {
            host.activate(more!.label, in: window, settle: 0.8)
            record("lazy-after-more", window)
        }
        if host.node("Load all", in: window) != nil {
            host.activate("Load all", in: window, settle: 1.0)
            record("lazy-after-all", window)
        }
        check("toolLazy", ChatScreenGoldens.toolLazy)
    }

    // MARK: Files

    func testFileStates() {
        let readDone = block(.fileReadTool(path: "/nonexistent/chat8/notes.txt"), Self.lines(12, prefix: "note"), .success, id: "tu-r")
        capture("read-done", sheet([readDone]))
        let readLive = block(.fileReadTool(path: "/root/a.txt"), "partial\ncontent", .running, id: "tu-rl")
        capture("read-live", sheet([readLive]))
        let writeLive = block(.fileWriteTool(path: "/root/app/main.swift"), "", .streaming(bytes: 40), id: "tu-wl")
        writeLive.streamingFileContent = "import Foundation\nprint(\"hi\")\n"
        capture("write-streaming", sheet([writeLive]))
        let writeLiveEmpty = block(.fileWriteTool(path: "/root/app/empty.swift"), "fallback content", .running, id: "tu-we")
        writeLiveEmpty.streamingFileContent = ""
        capture("write-streaming-empty", sheet([writeLiveEmpty]))
        let writeDone = block(.fileWriteTool(path: "/nonexistent/chat8/out.md"), "Wrote 120 bytes to /nonexistent/chat8/out.md",
                              .success, args: ["path": "/nonexistent/chat8/out.md", "content": "# Title\n\nBody text"], id: "tu-w")
        let writeSnap = ToolSnapshotItem(id: "tu-ws", toolName: "file_write",
                                         snapshot: ToolSnapshot(type: .text, text: "# From snapshot\nline two", mediaRef: nil, duration: nil),
                                         mediaResolver: { _ in URL(fileURLWithPath: "/dev/null") })
        capture("write-done", sheet([writeDone]))
        let writeSnapBlock = block(.fileWriteTool(path: "/x/y/snap.txt"), "Wrote it", .success, id: "tu-ws")
        capture("write-snapshot", sheet([writeSnapBlock], snapshots: [writeSnap]))
        check("toolFiles", ChatScreenGoldens.toolFiles)
    }

    func testFileEditStates() {
        let edited = block(.fileEditTool(path: "/root/src/app.py"), "Edited /root/src/app.py (1 replacement, 234 bytes)", .success,
                           args: ["old_string": "def a():\n    return 1", "new_string": "def a():\n    return 2\n# done"], id: "tu-e")
        edited.toolDuration = 0.35
        capture("edit-done", sheet([edited]))
        let failed = block(.fileEditTool(path: "/root/src/app.py"),
                           "Error: old_string not found in /root/src/app.py.\nFirst 20 lines:\n" + Self.lines(20, prefix: "src"),
                           .failed(message: "not found"), args: ["old_string": "missing", "new_string": "x"], id: "tu-f")
        capture("edit-failed", sheet([failed]))
        let cancelled = block(.fileEditTool(path: "/root/c.txt"), "", .cancelled, args: ["old_string": "a", "new_string": ""], id: "tu-c")
        capture("edit-cancelled", sheet([cancelled]))
        let streaming = block(.fileEditTool(path: "/root/s.txt"), "", .streaming(bytes: 9), id: "tu-s")
        streaming.streamingFileContent = "partial\nold"
        capture("edit-streaming", sheet([streaming]))
        let noData = block(.fileEditTool(path: ""), "Edited something", .success, id: "tu-n")
        capture("edit-no-args", sheet([noData]))
        check("toolEdits", ChatScreenGoldens.toolEdits)
    }

    // MARK: Browser and images

    func testBrowserStates() {
        let shot = png("shot.png").path
        let loading = block(.browserTool(action: "navigate"), "", .running, args: ["url": "https://example.com/start"], id: "tu-b1")
        capture("browser-live-loading", sheet([loading]))
        let liveShot = block(.browserTool(action: "click"), "", .running, id: "tu-b2")
        liveShot.imageFilePath = shot
        liveShot.browserURL = "https://example.com/page"
        capture("browser-live-image", sheet([loading, liveShot], at: 1))
        let js = block(.browserTool(action: "execute_js"), "{\"title\": \"Example\"}\u{1B}[0m", .success,
                       args: ["script": "return document.title"], id: "tu-b3")
        capture("browser-js-text-inherits-url", sheet([loading, liveShot, js], at: 2))
        let doneShot = block(.browserTool(action: "screenshot"), "Captured the page", .success, id: "tu-b4")
        doneShot.imageFilePath = shot
        capture("browser-done-image", sheet([doneShot]))
        let emptyResult = block(.browserTool(action: ""), "", .success, id: "tu-b5")
        capture("browser-done-empty", sheet([emptyResult]))
        let snapImage = block(.browserTool(action: "navigate"), "Loaded", .success, args: ["url": "https://snap.example"], id: "tu-b6")
        let snapURL = URL(fileURLWithPath: shot)
        let imageItem = ToolSnapshotItem(id: "tu-b6", toolName: "browser",
                                         snapshot: ToolSnapshot(type: .image, text: nil,
                                                                mediaRef: MediaRef(id: "m1", relativePath: "shot.png", mimeType: "image/png", originalFileName: nil),
                                                                duration: 1.5),
                                         mediaResolver: { _ in snapURL })
        capture("browser-snapshot-image", sheet([snapImage], snapshots: [imageItem]))
        let textItem = ToolSnapshotItem(id: "tu-b7", toolName: "browser",
                                        snapshot: ToolSnapshot(type: .text, text: "Page text from snapshot", mediaRef: nil, duration: nil),
                                        mediaResolver: { _ in snapURL })
        let snapText = block(.browserTool(action: "get_text"), "ignored", .success, id: "tu-b7")
        capture("browser-snapshot-text", sheet([snapText], snapshots: [textItem]))
        check("toolBrowser", ChatScreenGoldens.toolBrowser)
    }

    func testImageMemoryAndOtherKinds() {
        let image = block(.readImageTool(path: "/root/pic.png"), "Image 64x40", .success, id: "tu-i1")
        image.imageFilePath = png("pic.png", color: .systemPink).path
        capture("read-image", sheet([image]))
        let noImage = block(.readImageTool(path: "/root/missing.png"), "no file", .failed(message: "x"), id: "tu-i2")
        capture("read-image-missing", sheet([noImage]))
        let memLive = block(.memoryTool(action: "memory_write"), "", .running, args: ["content": "Remember: tea, not coffee"], id: "tu-m1")
        capture("memory-live", sheet([memLive]))
        let memDone = block(.memoryTool(action: "memory_get"), Self.lines(30, prefix: "fact"), .success, id: "tu-m2")
        capture("memory-done", sheet([memDone]))
        let memSnap = block(.memoryTool(action: "memory_search"), "result body", .success, id: "tu-m3")
        let memItem = ToolSnapshotItem(id: "tu-m3", toolName: "memory",
                                       snapshot: ToolSnapshot(type: .text, text: "snapshot memory text", mediaRef: nil, duration: 3),
                                       mediaResolver: { _ in URL(fileURLWithPath: "/dev/null") })
        capture("memory-snapshot", sheet([memSnap], snapshots: [memItem]))
        let info = block(.info, "Information block\nsecond line", .success, id: "tu-x1")
        capture("info", sheet([info]))
        let genericSnap = block(.memoryTool(action: ""), "c", nil, id: "tu-x2")
        capture("no-status", sheet([genericSnap]))
        capture("empty-list", sheet([]))
        check("toolOther", ChatScreenGoldens.toolOther)
    }

    // MARK: Navigation and actions

    func testStepNavigationAndCopy() {
        let a = block(.shellTool(command: "echo a"), "a", .success, id: "tu-1")
        let b = block(.fileWriteTool(path: "/root/b.txt"), "Wrote b", .success, args: ["content": "B body"], id: "tu-2")
        let c = block(.fileEditTool(path: "/root/c.txt"), "Edited (1 replacement)", .success,
                      args: ["old_string": "x", "new_string": "y"], id: "tu-3")
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        b.toolStartTime = start
        let window = capture("nav-middle", sheet([a, b, c], at: 1))
        UIPasteboard.general.string = ""
        host.activate("Copy", in: window, settle: 0.4)
        transcript += "pasteboard after copy: \(ChatGolden.clip(UIPasteboard.general.string ?? "nil"))\n"
        record("nav-copied", window)
        host.activate("Next step", in: window, settle: 0.6)
        record("nav-next", window)
        // The copied state outlives the step change (its 2 s reset is still pending).
        let copyLabel = host.node("Copy", in: window) != nil ? "Copy" : "Copied"
        transcript += "copy button on next step: \(copyLabel)\n"
        host.activate(copyLabel, in: window, settle: 0.4)
        transcript += "pasteboard after edit copy: \(ChatGolden.clip(UIPasteboard.general.string ?? "nil"))\n"
        host.activate("Previous step", in: window, settle: 0.6)
        host.activate("Previous step", in: window, settle: 0.6)
        record("nav-first", window)
        host.settle(window, 2.2)
        record("nav-first-after-copy-reset", window)
        check("toolNavigation", ChatScreenGoldens.toolNavigation)
    }

    // MARK: Floating tool bar

    func testFloatingToolBar() {
        let a = block(.shellTool(command: "npm test"), Self.lines(20, prefix: "ok"), .success, id: "tu-f1")
        let b = block(.fileEditTool(path: "/root/x.swift"), "", .running,
                      args: ["old_string": "let a = 1", "new_string": "let a = 2"], id: "tu-f2")
        let c = block(.browserTool(action: "navigate"), "", .success, id: "tu-f3")
        b.toolSummary = "Edit x.swift"
        let bar = FloatingToolBar(toolBlocks: [a, b, c], toolSnapshots: [])
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity, alignment: .bottom)
        let window = capture("floating-running-middle", bar, settle: 0.8)
        for label in ["Forward", "Back"] where host.node(label, in: window) != nil {
            host.activate(label, in: window, settle: 0.5)
            record("floating-after-\(label)", window)
        }
        UserDefaults.standard.set(false, forKey: "toolPreviewEnabled")
        let plain = FloatingToolBar(toolBlocks: [a], toolSnapshots: [])
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity, alignment: .bottom)
        capture("floating-single-no-preview", plain, settle: 0.8)
        UserDefaults.standard.removeObject(forKey: "toolPreviewEnabled")
        check("toolFloating", ChatScreenGoldens.toolFloating)
    }

    func testFloatingToolBarOpensSheetOrComputer() {
        let a = block(.shellTool(command: "ls"), "x", .running, id: "tu-o1")
        var opened: [UUID] = []
        let routed = FloatingToolBar(toolBlocks: [a], toolSnapshots: [])
            .environment(\.openSenkoComputer, { opened.append($0) })
            .frame(maxHeight: .infinity, alignment: .bottom)
        let window = capture("floating-computer", routed, settle: 0.8)
        if host.node("ls", in: window) != nil { host.activate("ls", in: window, settle: 0.8) }
        transcript += "opened computer: \(opened.map { $0 == a.id ? "block" : "other" })\n"
        record("floating-computer-after-tap", window)
        let local = FloatingToolBar(toolBlocks: [a], toolSnapshots: [])
            .frame(maxHeight: .infinity, alignment: .bottom)
        let w2 = host.host(local, width: 390, height: 844, settleFor: 0.6)
        if host.node("ls", in: w2) != nil { host.activate("ls", in: w2, settle: 1.2) }
        record("floating-local-after-tap", w2)
        check("toolFloatingOpen", ChatScreenGoldens.toolFloatingOpen)
    }
}
