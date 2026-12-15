import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The live tool sheet's decisions (chat-core PR 8): which body a block gets
/// and by which route, the navigation-bar button, what copy copies, stepping,
/// the browser address, the diff card, and the floating bar's shown step.
@MainActor
final class ToolLiveModelTests: XCTestCase {
    private func block(_ kind: AssistantBlockKind, _ content: String = "out", _ status: ToolBlockStatus? = .success,
                       args: [String: Any]? = nil, id: String? = "tu") -> AssistantBlock {
        let b = AssistantBlock(kind: kind, content: content, toolStatus: status, toolUseId: id)
        if let args, let data = try? JSONSerialization.data(withJSONObject: args) {
            b.toolInputArgs = String(data: data, encoding: .utf8)
        }
        return b
    }

    private let image = UIImage()
    private func loader(_ path: String) -> UIImage? { path.hasSuffix(".png") ? image : nil }

    private func textSnapshot(_ text: String?, id: String = "tu") -> ToolSnapshotItem {
        ToolSnapshotItem(id: id, toolName: "t", snapshot: ToolSnapshot(type: .text, text: text, mediaRef: nil, duration: nil),
                         mediaResolver: { _ in URL(fileURLWithPath: "/tmp/x") })
    }

    private func route(_ b: AssistantBlock, _ snapshot: ToolSnapshotItem? = nil) -> String {
        ToolLiveSelection.resolve(b, snapshot: snapshot, loadImage: loader).route
    }

    // MARK: Selection

    func testLiveRoutes() {
        XCTAssertEqual(route(block(.browserTool(action: "go"), "", .running)), "live.browser")
        XCTAssertEqual(route(block(.fileWriteTool(path: "/a"), "", .streaming(bytes: 1))), "live.write")
        XCTAssertEqual(route(block(.fileEditTool(path: "/a"), "", .running)), "live.edit")
        XCTAssertEqual(route(block(.fileReadTool(path: "/a"), "", .running)), "live.read")
        XCTAssertEqual(route(block(.memoryTool(action: "m"), "", .running)), "live.memory")
        XCTAssertEqual(route(block(.shellTool(command: "ls"), "", .running)), "live.output")
        XCTAssertEqual(route(block(.readImageTool(path: "/a.png"), "", .running)), "live.output")
        // Live wins over a snapshot.
        XCTAssertEqual(route(block(.shellTool(command: "ls"), "", .running), textSnapshot("x")), "live.output")
    }

    func testLiveWriteShowsStreamedTextUnlessEmpty() {
        let b = block(.fileWriteTool(path: "/a"), "fallback", .running)
        b.streamingFileContent = "streamed"
        guard case .editor(let text, let streaming) = ToolLiveSelection.resolve(b, snapshot: nil).body else { return XCTFail() }
        XCTAssertEqual(text, "streamed")
        XCTAssertTrue(streaming)
        b.streamingFileContent = ""
        guard case .editor(let fallback, _) = ToolLiveSelection.resolve(b, snapshot: nil).body else { return XCTFail() }
        XCTAssertEqual(fallback, "fallback")
    }

    func testSnapshotRoutes() {
        XCTAssertEqual(route(block(.fileWriteTool(path: "/a")), textSnapshot("t")), "snapshot.write")
        XCTAssertEqual(route(block(.fileWriteTool(path: "/a")), textSnapshot("")), "snapshot.empty")
        XCTAssertEqual(route(block(.fileEditTool(path: "/a")), textSnapshot(nil)), "snapshot.edit")
        XCTAssertEqual(route(block(.fileReadTool(path: "/a")), textSnapshot("t")), "snapshot.read")
        XCTAssertEqual(route(block(.memoryTool(action: "m")), textSnapshot(nil)), "snapshot.memory")
        XCTAssertEqual(route(block(.browserTool(action: "b")), textSnapshot("t")), "snapshot.browser")
        XCTAssertEqual(route(block(.browserTool(action: "b")), textSnapshot("")), "snapshot.empty")
        XCTAssertEqual(route(block(.shellTool(command: "c")), textSnapshot("t")), "snapshot.text")
        let ref = MediaRef(id: "1", relativePath: "x", mimeType: "image/png", originalFileName: nil)
        func imageItem(_ ref: MediaRef?, _ url: String) -> ToolSnapshotItem {
            ToolSnapshotItem(id: "tu", toolName: "t", snapshot: ToolSnapshot(type: .image, text: "ignored", mediaRef: ref, duration: nil),
                             mediaResolver: { _ in URL(fileURLWithPath: url) })
        }
        XCTAssertEqual(route(block(.browserTool(action: "b")), imageItem(ref, "/s.png")), "snapshot.image")
        XCTAssertEqual(route(block(.browserTool(action: "b")), imageItem(ref, "/s.jpg")), "snapshot.image.unreadable")
        XCTAssertEqual(route(block(.browserTool(action: "b")), imageItem(nil, "/s.png")), "snapshot.image.none")
    }

    func testSnapshotMemoryPrefersArgumentsThenSnapshotThenContent() {
        let withArgs = block(.memoryTool(action: "w"), "content", args: ["content": "args"])
        let withSnap = block(.memoryTool(action: "w"), "content")
        guard case .memory(let a, _, _) = ToolLiveSelection.resolve(withArgs, snapshot: textSnapshot("snap")).body,
              case .memory(let b, _, _) = ToolLiveSelection.resolve(withSnap, snapshot: textSnapshot("snap")).body,
              case .memory(let c, _, _) = ToolLiveSelection.resolve(withSnap, snapshot: textSnapshot(nil)).body
        else { return XCTFail() }
        XCTAssertEqual([a, b, c], ["args", "snap", "content"])
    }

    func testFinishedRoutes() {
        let shot = block(.browserTool(action: "b"))
        XCTAssertEqual(route(shot), "done.browser.text")
        shot.imageFilePath = "/s.png"
        XCTAssertEqual(route(shot), "done.browser.image")
        let pic = block(.readImageTool(path: "/p"))
        XCTAssertEqual(route(pic), "done.image.missing")
        pic.imageFilePath = "/p.png"
        XCTAssertEqual(route(pic), "done.image")
        XCTAssertEqual(route(block(.fileEditTool(path: "/a"))), "done.edit")
        XCTAssertEqual(route(block(.fileWriteTool(path: "/a"))), "done.file")
        XCTAssertEqual(route(block(.fileReadTool(path: "/a"))), "done.file")
        XCTAssertEqual(route(block(.memoryTool(action: "m"))), "done.memory")
        XCTAssertEqual(route(block(.shellTool(command: "c"))), "done.output")
        XCTAssertEqual(route(block(.info, "x", nil)), "done.output")
        // A snapshot that doesn't match by id is not used (the sheet matches by toolUseId).
        XCTAssertEqual(route(block(.shellTool(command: "c"), id: nil)), "done.output")
    }

    // MARK: Navigation bar

    func testAccessory() {
        func acc(_ k: AssistantBlockKind, live: Bool = false, takeOver: Bool = false, browser: Bool = false) -> ToolSheetAccessory {
            ToolSheetAccessory.resolve(kind: k, isLive: live, canTakeOver: takeOver, hasBrowser: browser)
        }
        XCTAssertEqual(acc(.browserTool(action: ""), live: true, takeOver: true), .takeOver)
        XCTAssertEqual(acc(.browserTool(action: ""), live: true, takeOver: true, browser: true), .takeOver)
        XCTAssertEqual(acc(.browserTool(action: ""), live: false, takeOver: true, browser: true), .browser)
        XCTAssertEqual(acc(.browserTool(action: ""), live: true, browser: true), .browser)
        XCTAssertEqual(acc(.browserTool(action: "")), .terminal)
        XCTAssertEqual(acc(.fileWriteTool(path: "")), .copyWrite)
        XCTAssertEqual(acc(.fileReadTool(path: "")), .copyRead)
        XCTAssertEqual(acc(.fileEditTool(path: "")), .copyEdit)
        XCTAssertEqual(acc(.readImageTool(path: "")), .copyImage)
        XCTAssertEqual(acc(.memoryTool(action: "")), .copyMemory)
        XCTAssertEqual(acc(.shellTool(command: "x"), live: true, takeOver: true), .terminal)
        XCTAssertEqual(acc(.thinking), .terminal)
    }

    func testCopyPayload() {
        let write = block(.fileWriteTool(path: "/a"), "result", args: ["content": "args body"])
        XCTAssertEqual(ToolCopyPayload.resolve(write), .text("args body"))
        write.streamingFileContent = ""
        XCTAssertEqual(ToolCopyPayload.resolve(write), .text(""))
        XCTAssertEqual(ToolCopyPayload.resolve(block(.fileWriteTool(path: "/a"), "result")), .text("result"))
        XCTAssertEqual(ToolCopyPayload.resolve(block(.fileReadTool(path: "/a"), "file text")), .text("file text"))
        let edit = block(.fileEditTool(path: "/a"), "r", args: ["old_string": "o", "new_string": "n"])
        XCTAssertEqual(ToolCopyPayload.resolve(edit), .text("OLD:\no\n\nNEW:\nn"))
        XCTAssertEqual(ToolCopyPayload.resolve(block(.fileEditTool(path: "/a"), "r", args: ["old_string": "o"])), .text("r"))
        let picture = block(.readImageTool(path: "/a"))
        picture.imageFilePath = "/img.png"
        XCTAssertEqual(ToolCopyPayload.resolve(picture), .imageFile("/img.png"))
        XCTAssertEqual(ToolCopyPayload.resolve(block(.memoryTool(action: "m"), "c", args: ["content": ""])), .text(""))
        XCTAssertEqual(ToolCopyPayload.resolve(block(.shellTool(command: "x"))), .nothing)
    }

    func testArgumentsParsing() {
        XCTAssertNil(ToolCallArguments(json: nil).content)
        XCTAssertNil(ToolCallArguments(json: "not json").url)
        XCTAssertNil(ToolCallArguments(json: "[1,2]").script)
        let args = ToolCallArguments(json: #"{"url":"","script":"go()","content":"","old_string":"a","new_string":1}"#)
        XCTAssertNil(args.url)
        XCTAssertEqual(args.script, "go()")
        XCTAssertEqual(args.content, "")
        XCTAssertNil(args.edit)
    }

    // MARK: Stepping, address, diff, bar

    func testStepPosition() {
        let middle = ToolStepPosition(index: 1, count: 3)
        XCTAssertTrue(middle.canGoBack && middle.canGoForward)
        XCTAssertFalse(ToolStepPosition(index: 0, count: 1).showsStepper(isLive: false))
        XCTAssertTrue(ToolStepPosition(index: 0, count: 1).showsStepper(isLive: true))
        XCTAssertEqual(ToolStepPosition.clampedIndex(7, count: 3), 2)
        XCTAssertNil(ToolStepPosition.clampedIndex(0, count: 0))
    }

    func testBrowserAddressFallsBackToEarlierSteps() {
        let first = block(.shellTool(command: "x"), args: ["url": "https://shell-args.example"])
        let second = block(.browserTool(action: "a"))
        second.browserURL = ""
        let third = block(.browserTool(action: "b"))
        let blocks = [first, second, third]
        XCTAssertEqual(ToolBrowserAddress.resolve(blocks, current: 2, block: third), "https://shell-args.example")
        second.browserURL = "https://second.example"
        XCTAssertEqual(ToolBrowserAddress.resolve(blocks, current: 2, block: third), "https://second.example")
        third.toolInputArgs = #"{"url":"https://own.example"}"#
        XCTAssertEqual(ToolBrowserAddress.resolve(blocks, current: 2, block: third), "https://own.example")
        XCTAssertEqual(ToolBrowserAddress.resolve(blocks, current: 0, block: first), "")
        // A stale index walks back from the last step.
        XCTAssertEqual(ToolBrowserAddress.resolve(blocks, current: 9, block: block(.browserTool(action: ""))), "https://second.example")
    }

    func testDiffModel() {
        let done = block(.fileEditTool(path: "/r/a.py"), "Edited (1 replacement, 9 bytes)",
                         args: ["old_string": "ab", "new_string": "cde"])
        let model = ToolDiffModel(done, streaming: false)
        XCTAssertEqual(model.fileName, "a.py")
        XCTAssertEqual(model.sizeLabel, "5 B")
        XCTAssertEqual(model.resultDetail, "(1 replacement, 9 bytes)")
        XCTAssertEqual(model.outcome, .edited)
        XCTAssertNil(model.errorText)
        XCTAssertTrue(model.hasEdit)
        let failed = block(.fileEditTool(path: "/r/a.py"), "Error: nope (x)", .failed(message: ""), args: ["old_string": "a", "new_string": "b"])
        XCTAssertEqual(ToolDiffModel(failed, streaming: false).errorText, "nope (x)")
        let cancelledEmpty = block(.fileEditTool(path: "/r/a.py"), "", .cancelled, args: ["old_string": "a", "new_string": "b"])
        XCTAssertNil(ToolDiffModel(cancelledEmpty, streaming: false).errorText)
        let streaming = block(.fileEditTool(path: ""), "", .running)
        XCTAssertFalse(ToolDiffModel(streaming, streaming: true).hasEdit)
        streaming.streamingFileContent = "x"
        let live = ToolDiffModel(streaming, streaming: true)
        XCTAssertTrue(live.hasEdit)
        XCTAssertEqual(live.sizeLabel, "streaming…")
        XCTAssertNil(live.resultDetail)
        XCTAssertEqual(ToolDiffModel(block(.shellTool(command: "")), streaming: false).path, "file")
    }

    func testFloatingBarShowsPinnedThenRunningThenLast() {
        let blocks = [block(.shellTool(command: "a")), block(.shellTool(command: "b"), "", .running),
                      block(.shellTool(command: "c")), block(.shellTool(command: "d"), "", .streaming(bytes: 1)),
                      block(.shellTool(command: "e"))]
        XCTAssertEqual(ToolBarSelection.displayedIndex(selected: nil, blocks: blocks), 3)
        XCTAssertEqual(ToolBarSelection.displayedIndex(selected: 1, blocks: blocks), 1)
        XCTAssertEqual(ToolBarSelection.displayedIndex(selected: 9, blocks: blocks), 3)
        XCTAssertEqual(ToolBarSelection.displayedIndex(selected: nil, blocks: Array(blocks.prefix(1))), 0)
    }

    func testLabels() {
        XCTAssertEqual(ToolKindLabels.sheetTitle(.fileEditTool(path: "")), "Senko is editing File")
        XCTAssertEqual(ToolKindLabels.sheetTitle(.thinking), "Senko")
        XCTAssertEqual(ToolKindLabels.contentHeader(.readImageTool(path: "/a/b.png")), "b.png")
        XCTAssertEqual(ToolKindLabels.contentHeader(.info), "")
        XCTAssertEqual(ToolKindLabels.thumbnailHeader(.shellTool(command: "")), "$ shell")
        XCTAssertEqual(ToolKindLabels.thumbnailHeader(.fileReadTool(path: "/dir/")), AppLocalized("Read file"))
        XCTAssertEqual(ToolKindLabels.thumbnailHeader(.fileWriteTool(path: "/a/b.txt")), "b.txt")
        let b = block(.shellTool(command: "make"))
        b.toolSummary = "Build\nit"
        XCTAssertEqual(ToolKindLabels.subtitle(b), "Build it")
        XCTAssertEqual(ToolKindLabels.barTitle(b), "Build\nit")
        b.toolSummary = ""
        XCTAssertEqual(ToolKindLabels.subtitle(b), "make")
        XCTAssertEqual(ToolCardHeight.minimum(containerWidth: 424, docked: false), 300)
        XCTAssertEqual(ToolCardHeight.minimum(containerWidth: 424, docked: true), 200)
        XCTAssertEqual(ToolCardHeight.minimum(containerWidth: 1000, docked: true), 240)
        XCTAssertEqual(ToolSizeCaption.make("abc", streaming: true), "3 B received")
        XCTAssertNil(RuntimeFileText<EmptyView>.decode([UInt8]()))
        XCTAssertNil(RuntimeFileText<EmptyView>.decode([65, 0, 66]))
        XCTAssertEqual(RuntimeFileText<EmptyView>.decode([72, 105]), "Hi")
    }
}

