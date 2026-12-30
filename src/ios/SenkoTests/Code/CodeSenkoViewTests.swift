import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Code's Senko tab and pane on the shared panel (Phase 3 Task 2): ⌘K and the edit menu put the selection on the one
/// chip (the current file stays in the note), the empty state with the Senko mark and the project's examples, the
/// context line following the cursor, and a touch beside the Senko pane reaching the editor. Android twin:
/// code/senko/CodeSenkoViewTest.kt.
@MainActor
final class CodeSenkoViewTests: XCTestCase {
    nonisolated(unsafe) private var base: URL!
    nonisolated(unsafe) private var store: CodeStore!
    private var coordinator: CodeCoordinator!
    private var models: [CodeWorkspaceModel] = []
    private var harness: AgentLoopHarness!
    private var screen: ChatScreenHost?
    private static let source = "let a = 1\nlet b = 2\nlet c = 3\n"

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeSenkoViewTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                          appData: base.appendingPathComponent("AppData", isDirectory: true),
                          trash: base.appendingPathComponent("Trash", isDirectory: true))
        coordinator = CodeCoordinator(store: store)
        harness = AgentLoopHarness()
        await harness.start()
        harness.vm.kernelStatus = .booted
    }

    override func tearDown() async throws {
        screen?.tearDown()
        screen = nil
        for model in models { await model.close(answered: true) }
        models = []
        harness.vm.detach()
        await harness.stop()
        harness = nil
        await coordinator.closeAll()
        try? FileManager.default.removeItem(at: base)
    }

    // MARK: Fixtures

    /// A library project holding Sources/app.swift and README.md, loaded, with app.swift open and the chat attached to
    /// the harness's view model.
    private func workspace(_ name: String = "Marks") async throws -> (CodeWorkspaceModel, CodeEditorHost) {
        let recent = try await coordinator.create(name: name)
        for (rel, text) in ["Sources/app.swift": Self.source, "README.md": "# \(name)\n"] {
            let url = store.library.appendingPathComponent(name).appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator, autosaveDelay: .seconds(60))
        models.append(model)
        let vm = harness.vm!
        model.senkoLoadVM = { _ in vm }
        await model.load()
        await model.open("Sources/app.swift")
        let host = try XCTUnwrap(model.senko)
        await model.senkoOpening?.value
        return (model, host)
    }

    private func select(_ model: CodeWorkspaceModel, _ selection: CodeSel) throws {
        let index = try XCTUnwrap(model.activeIndex)
        model.tabSet[index].selections = [selection]
    }

    private func hosted<V: View>(_ view: V, width: CGFloat = 390, height: CGFloat = 844) async throws -> (ChatScreenHost, UIWindow) {
        let screen = ChatScreenHost()
        try await screen.waitForScene()
        self.screen = screen
        return (screen, screen.host(view, width: width, height: height, settleFor: 1.0))
    }

    private func waitUntil(timeout: Double = 10, _ condition: () -> Bool) async throws -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end { try await Task.sleep(for: .milliseconds(50)) }
        return condition()
    }

    private static func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews { if let found = find(type, in: sub) { return found } }
        return nil
    }

    // MARK: The chip

    /// ⌘K (and the edit menu, which runs the same command) puts the selection on the chip; a new selection asked about
    /// replaces it; ✕ clears it; a caret clears a chip left from before; while a message runs the chip stays as it was
    /// sent. The phone's Senko panel comes into view; on wide the Senko column does.
    func testChipFollowsSelectionAndClears() async throws {
        let (model, host) = try await workspace()
        XCTAssertTrue(CodeShortcuts.isAvailable(.askSenko), "⌘K is on in Phase 3")
        model.choose(.code)
        try select(model, CodeSel(anchor: CodePos(line: 0, col: 0), head: CodePos(line: 1, col: 9)))
        host.askAboutSelection()
        XCTAssertEqual(host.state.chip?.label, "app.swift:1–2")
        XCTAssertEqual(host.chip?.text, "let a = 1\nlet b = 2")
        XCTAssertTrue(model.senkoOpen, "the phone shows Senko's panel")
        XCTAssertEqual(model.phoneTab, .code, "over the editor")

        model.choose(.code)
        try select(model, CodeSel(anchor: CodePos(line: 2, col: 5), head: CodePos(line: 2, col: 4)))
        host.askAboutSelection()
        XCTAssertEqual(host.state.chip?.label, "app.swift:3", "the chip follows the new selection")
        XCTAssertEqual(host.chip?.text, "c")

        host.state.onRemoveChip()
        XCTAssertNil(host.state.chip, "✕ clears it")
        XCTAssertNil(host.chip)

        host.askAboutSelection()
        XCTAssertEqual(host.state.chip?.label, "app.swift:3")
        try select(model, CodeSel(caret: CodePos(line: 1, col: 0)))
        host.askAboutSelection()
        XCTAssertNil(host.state.chip, "a caret leaves no chip")

        // While a message runs, the chip it was sent with stays.
        try select(model, CodeSel(anchor: CodePos(line: 0, col: 0), head: CodePos(line: 0, col: 3)))
        host.askAboutSelection()
        harness.provider.script(.stall([]))
        harness.vm.inputText = "rename it"
        harness.vm.send()
        let running = await harness.waitUntil(timeout: 20) { self.harness.vm.isProcessing }
        XCTAssertTrue(running)
        try select(model, CodeSel(anchor: CodePos(line: 1, col: 0), head: CodePos(line: 2, col: 3)))
        host.askAboutSelection()
        XCTAssertEqual(host.state.chip?.label, "app.swift:1", "the running message keeps its chip")
        harness.vm.cancel()
        _ = await harness.waitUntil(timeout: 20) { !self.harness.vm.isProcessing }

        // Wide, with room for the Senko column: it opens beside Code, which stays.
        model.layout = .wide
        model.senkoInMiddle = false
        model.senkoOpen = false
        model.choose(.code)
        host.askAboutSelection()
        XCTAssertTrue(model.senkoOpen)
        XCTAssertFalse(model.senkoCoversStage)
        XCTAssertEqual(host.state.chip?.label, "app.swift:2–3")
        model.senkoOpen = false
        model.senkoInMiddle = true
        host.askAboutSelection()
        XCTAssertTrue(model.senkoOpen && model.senkoCoversStage, "with none, it fills the stage")
    }

    /// The file in view is never a chip: with a caret, Ask Senko leaves the chip empty and the note names the file.
    func testFileIsNoteNotChip() async throws {
        let (model, host) = try await workspace()
        try select(model, CodeSel(caret: CodePos(line: 2, col: 0)))
        host.askAboutSelection()
        XCTAssertNil(host.state.chip)
        let note = await host.contextNote()
        XCTAssertTrue(note.contains("Open file: Sources/app.swift, line 3"), note)
        XCTAssertFalse(note.contains("Selected:"), note)
    }

    // MARK: The empty state

    /// No messages yet: the Senko mark (ember, above the title), "Tell Senko what you want to change in <project>." and
    /// three examples, each an icon and a label, built from the project; a tap puts one in the composer. The panel fills
    /// the tab with no grabber or ✕, and the first message takes the empty state away.
    func testEmptyStateUsesSenkoMark() async throws {
        // A project chat nobody has sent from yet: no stored session.
        harness.vm.sessionId = nil
        let (model, host) = try await workspace()
        let (screen, window) = try await hosted(CodeSenkoView(host: host))
        _ = try await waitUntil { screen.node(id: "code.senko.empty", in: window) != nil }
        XCTAssertNotNil(screen.node(id: "code.senko.panel", in: window))
        XCTAssertNil(screen.node(id: "code.senko.grabber", in: window))
        XCTAssertNil(screen.node(id: "code.senko.close", in: window))
        let empty = try XCTUnwrap(screen.node(id: "code.senko.empty", in: window))
        let title = try XCTUnwrap(screen.node(id: "code.senko.empty.title", in: window))
        XCTAssertEqual(title.label, AppLocalized("Tell Senko what you want to change in \("Marks")."))

        let examples = CodeSenkoEmptyState.examples(project: "Marks", workspace: model)
        XCTAssertEqual(examples.map(\.symbol), ["text.book.closed", "magnifyingglass", "checkmark.circle"])
        XCTAssertEqual(examples[1].text, AppLocalized("Find where \("app") is handled"), "built from the file in view")
        for (index, example) in examples.enumerated() {
            let row = try XCTUnwrap(screen.node(id: "code.senko.empty.example.\(index)", in: window))
            XCTAssertEqual(row.label, example.text)
            XCTAssertTrue(row.traits.contains(.button))
            XCTAssertGreaterThanOrEqual(row.frame.height, 44 - 0.01)
        }

        // The mark: ember pixels between the empty state's top and its title.
        let region = CGRect(x: empty.frame.minX, y: empty.frame.minY, width: empty.frame.width,
                            height: max(0, title.frame.minY - empty.frame.minY))
        XCTAssertGreaterThan(Self.emberPixels(in: window, region: region), 40, "the ember Senko mark above the title")

        XCTAssertTrue(try XCTUnwrap(screen.node(id: "code.senko.empty.example.0", in: window)).object.accessibilityActivate())
        screen.settle(window, 0.3)
        XCTAssertEqual(harness.vm.inputText, examples[0].text, "a tap puts the example in the composer")

        harness.vm.messages.append(ChatMessage(role: .user, content: examples[0].text, blocks: []))
        screen.settle(window, 0.8)
        XCTAssertNil(screen.node(id: "code.senko.empty", in: window), "the first message takes it away")
        XCTAssertNotNil(screen.node(id: "code.senko.transcript", in: window))
    }

    /// Without a source file open, "Find where …" names the project.
    func testExamplesFallBackToTheProject() async throws {
        let (model, _) = try await workspace("Tide")
        await model.open("README.md")
        let examples = CodeSenkoEmptyState.examples(project: "Tide", workspace: model)
        XCTAssertEqual(examples[1].text, AppLocalized("Find where \("app") is handled"), "another open source file's name")
        XCTAssertEqual(CodeSenkoEmptyState.examples(project: "Tide", workspace: nil)[1].text,
                       AppLocalized("Find where \("Tide") is handled"))
    }

    // MARK: The context line and the editor

    /// The panel's context line is the file and the cursor's line, and follows the cursor as the editor moves it; the
    /// edit menu offers Ask Senko only while text is selected.
    func testContextLineFollowsCursor() async throws {
        let (model, host) = try await workspace()
        model.choose(.code)
        let (screen, window) = try await hosted(CodeWorkspaceView(model: model))
        var found: CodeTextView?
        _ = try await waitUntil { found = Self.find(CodeTextView.self, in: window); return found != nil }
        let view = try XCTUnwrap(found, "the Code tab shows the editor")
        XCTAssertEqual(host.state.contextLine, AppLocalized("\("app.swift") · line \(1)"))

        view.selections = [CodeSel(caret: CodePos(line: 2, col: 1))]
        XCTAssertEqual(host.state.contextLine, AppLocalized("\("app.swift") · line \(3)"))
        XCTAssertTrue(view.askSenkoMenuItems().isEmpty, "no Ask Senko for a caret")
        view.selections = [CodeSel(anchor: CodePos(line: 1, col: 0), head: CodePos(line: 1, col: 9))]
        XCTAssertEqual(host.state.contextLine, AppLocalized("\("app.swift") · line \(2)"))
        let items = view.askSenkoMenuItems()
        XCTAssertEqual(items.count, 1, "Ask Senko in the edit menu")
        XCTAssertEqual((items.first as? UIAction)?.title, AppLocalized("Ask Senko"))
        XCTAssertNotNil((items.first as? UIAction)?.image, "with the Senko mark")

        // The menu's command: the chip, then Senko's panel showing the cursor's line.
        view.commandHost?.run(.askSenko)
        XCTAssertEqual(host.state.chip?.label, "app.swift:2")
        XCTAssertTrue(model.senkoOpen)
        let shown = try await waitUntil { screen.node(id: "code.senko.context", in: window) != nil }
        XCTAssertTrue(shown)
        XCTAssertEqual(screen.node(id: "code.senko.context", in: window)?.label, AppLocalized("\("app.swift") · line \(2)"))
        XCTAssertNotNil(screen.node(id: "code.senko.chip", in: window))
    }

    /// iPad-sized window, three panes: the Senko pane is a plain sibling of the editor in the workspace's SwiftUI tree,
    /// so a touch in the editor's column reaches the editor and one in the pane reaches the panel.
    func testTouchBesideThePaneReachesTheEditor() async throws {
        let (model, _) = try await workspace()
        model.choose(.code)
        model.senkoOpen = true
        let (screen, window) = try await hosted(CodeWorkspaceView(model: model), width: 1210, height: 834)
        // The panel's node is there before the editor has its place in the wide layout.
        let placed = try await waitUntil {
            guard model.layout == .wide, let editor = Self.find(CodeTextView.self, in: window),
                  let panel = screen.node(id: "code.senko.panel", in: window) else { return false }
            return editor.convert(editor.bounds, to: window).maxX <= panel.frame.minX
        }
        XCTAssertTrue(placed, "the pane is beside the editor")
        XCTAssertEqual(model.layout, .wide)
        XCTAssertFalse(model.senkoInMiddle)
        let editor = try XCTUnwrap(Self.find(CodeTextView.self, in: window))
        let panel = try XCTUnwrap(screen.node(id: "code.senko.panel", in: window))
        let editorFrame = editor.convert(editor.bounds, to: window)
        XCTAssertLessThanOrEqual(editorFrame.maxX, panel.frame.minX, "the pane is beside the editor")
        // In the editor's column, clear of the divider's drag area.
        let beside = CGPoint(x: editorFrame.midX, y: editorFrame.midY)
        let hit = try XCTUnwrap(window.hitTest(beside, with: nil))
        XCTAssertTrue(hit === editor || hit.isDescendant(of: editor), "a touch beside the pane reaches the editor, got \(hit)")
        let inPane = window.hitTest(CGPoint(x: panel.frame.midX, y: panel.frame.midY), with: nil)
        XCTAssertFalse(inPane === editor || inPane?.isDescendant(of: editor) == true)
    }

    // MARK: Pixels

    /// How many pixels in `region` (window points) are the light-mode ember.
    private static func emberPixels(in window: UIWindow, region: CGRect) -> Int {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard let cg = image.cgImage else { return 0 }
        let width = cg.width, height = cg.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(SenkoColor.ember).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
        let area = region.intersection(window.bounds).integral
        guard !area.isNull, area.width > 0, area.height > 0 else { return 0 }
        var count = 0
        for y in Int(area.minY)..<min(height, Int(area.maxY)) {
            for x in Int(area.minX)..<min(width, Int(area.maxX)) {
                let i = (y * width + x) * 4
                let dr = abs(CGFloat(pixels[i]) / 255 - r), dg = abs(CGFloat(pixels[i + 1]) / 255 - g)
                let db = abs(CGFloat(pixels[i + 2]) / 255 - b)
                if dr < 0.08, dg < 0.08, db < 0.08 { count += 1 }
            }
        }
        return count
    }
}
