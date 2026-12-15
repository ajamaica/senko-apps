import UIKit
import XCTest
@testable import Senko

/// Chat spec part B (§B.3, test gaps B.13 3–7, 11–12): one tool call run for
/// real through `executeSingleToolUse` on a booted runtime — truncated-write
/// refusal, model-facing output composition, the new-files report, the
/// streaming display cap, the delay countdown and Stop, and `read_image`.
///
/// Observed: the outcome's result part (what the model receives) and the
/// tool block (what the user sees).
@MainActor
final class ChatToolExecutionCharacterizationTests: XCTestCase {
    private typealias G = ProviderGraph
    private let fx = SharedSessionFixture()
    private var swap: SharedProviderConfigSwap?
    private var vm: AIChatViewModel!
    private var sid = ""

    static let cancelReminder =
        "<system-reminder>The user cancelled this operation. The returned result may be incomplete.</system-reminder>"

    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        try await Task.detached(priority: .userInitiated) { try SandboxKernel.shared.boot() }.value
        sid = await fx.makeSession()
        vm = AIChatViewModel()
        vm.sessionId = sid
        await ExecutionCoordinator.shared.mountForSession(sid)
    }

    override func tearDown() async throws {
        vm = nil
        await fx.cleanUp()
        swap?.restore()
        swap = nil
    }

    // MARK: - Driving one call

    private struct Run {
        let content: String
        let isError: Bool
        let imageData: Data?
        let block: AssistantBlock
        let cancelled: Bool
    }

    private func catalogue() -> [AgentToolDefinition] {
        vm.memoryEnabled = true
        return vm.makeAgentTools()
    }

    private func kind(for name: String, _ args: [String: Any]) -> AssistantBlockKind {
        switch name {
        case "shell_execute": return .shellTool(command: args["command"] as? String ?? "")
        case "file_write": return .fileWriteTool(path: args["path"] as? String ?? "")
        case "file_read": return .fileReadTool(path: args["path"] as? String ?? "")
        case "read_image": return .readImageTool(path: args["path"] as? String ?? "")
        default: return .text
        }
    }

    private func prepare(_ name: String, _ args: [String: Any], id: String) -> (msgIdx: Int, entry: AIChatViewModel.StreamResult.ToolEntry) {
        let block = AssistantBlock(kind: kind(for: name, args), content: "Executing...", toolStatus: .running, toolUseId: id)
        block.toolStartTime = Date()
        let message = ChatMessage(role: .assistant, content: "", blocks: [block])
        vm.messages.append(message)
        let entry = AIChatViewModel.StreamResult.ToolEntry(id: id, name: name, args: args, blockIdx: 0, metadata: nil, inputChunkRing: [])
        return (vm.messages.count - 1, entry)
    }

    private func run(_ name: String, _ args: [String: Any], raw: [String] = [], budget: Int = 20,
                     tools: [AgentToolDefinition]? = nil) async -> Run {
        let id = "char-\(UUID().uuidString.prefix(8))"
        var (msgIdx, entry) = prepare(name, args, id: id)
        if !raw.isEmpty {
            entry = AIChatViewModel.StreamResult.ToolEntry(id: id, name: name, args: args, blockIdx: 0, metadata: nil, inputChunkRing: raw)
        }
        let outcome = await vm.executeSingleToolUse(tu: entry, msgIdx: msgIdx, tools: tools ?? catalogue(),
                                                    batchBudget: AIChatViewModel.BatchImageBudget(initial: budget))
        guard case .toolResult(_, _, let content, let isError, let imageData, _, _, _) = outcome.resultPart else {
            XCTFail("not a tool result")
            return Run(content: "", isError: true, imageData: nil, block: vm.messages[msgIdx].blocks[0], cancelled: outcome.cancelled)
        }
        return Run(content: content, isError: isError, imageData: imageData, block: vm.messages[msgIdx].blocks[0],
                   cancelled: outcome.cancelled)
    }

    private func statusLabel(_ block: AssistantBlock) -> String { block.toolStatus?.label ?? "nil" }

    // MARK: - Truncated arguments

    func testTruncatedFileWriteIsRefusedAndNothingIsWritten() async throws {
        let path = "/var/senko/workspace/char-trunc-\(UUID().uuidString.prefix(6)).txt"
        let r = await run("file_write", [:], raw: ["{\"tool_title\":\"t\",\"path\":\"\(path)\",\"content\":\"hal"])
        XCTAssertTrue(r.isError)
        XCTAssertTrue(r.content.contains(path), r.content)
        XCTAssertTrue(r.content.contains("truncation+"), r.content)
        XCTAssertTrue(statusLabel(r.block).hasPrefix("failed("), statusLabel(r.block))
        let probe = await run("shell_execute", ["tool_title": "t", "command": "test -e \(path) && echo yes || echo no"])
        XCTAssertEqual(probe.content.trimmingCharacters(in: .whitespacesAndNewlines), "no")
    }

    /// The ring holds several ACCUMULATED snapshots, not deltas. The repair
    /// must read the newest one; joining them never parsed, so truncated
    /// writes fell through to the generic "Blocked invalid tool call".
    func testTruncatedFileWriteWithMultiSnapshotRingIsRecognisedAsTruncated() async {
        let path = "/var/senko/workspace/char-ring-\(UUID().uuidString.prefix(6)).txt"
        let full = "{\"tool_title\":\"t\",\"path\":\"\(path)\",\"content\":\"hello wor"
        let ring = [String(full.prefix(12)), String(full.prefix(30)), full]
        let r = await run("file_write", [:], raw: ring)
        XCTAssertTrue(r.isError)
        XCTAssertTrue(r.content.contains("truncation+"), r.content)
        XCTAssertFalse(r.content.contains("Tool call rejected before execution"), r.content)
        XCTAssertEqual(r.block.content, "Blocked: arguments were truncated in transit")
    }

    func testTruncatedShellCallStillRunsButIsFlagged() async {
        let r = await run("shell_execute", [:], raw: ["{\"tool_title\":\"t\",\"command\":\"echo hi"])
        XCTAssertTrue(r.content.hasPrefix("hi"), r.content)
        XCTAssertTrue(r.content.contains("truncation+\"}"), r.content)
        XCTAssertTrue(r.content.hasSuffix("</system-reminder>"), r.content)
        XCTAssertTrue(statusLabel(r.block).hasPrefix("failed("), "success but truncated shows as failed: \(statusLabel(r.block))")
    }

    // MARK: - Output composition

    func testEmptyOutputBecomesNoOutput() async {
        let r = await run("shell_execute", ["tool_title": "t", "command": "true"])
        XCTAssertEqual(r.content, "(command completed with no output)")
        XCTAssertFalse(r.isError)
        XCTAssertEqual(statusLabel(r.block), "success")
    }

    func testLongShellOutputKeepsHeadAndTailAndIsOffloaded() async throws {
        let r = await run("shell_execute", ["tool_title": "t",
                                            "command": "head -c 10000 /dev/zero | tr '\\0' a; head -c 10000 /dev/zero | tr '\\0' b"])
        XCTAssertEqual(Self.runs(String(r.content.prefix(while: { $0 != "[" }))), "a×7500|\n\n...\n\n|b×7500|\n\n")
        XCTAssertTrue(r.content.contains("\n\n[OUTPUT TRUNCATED] Full output (20000 chars) saved to: /var/senko/offloads/shell_execute_"),
                      r.content.suffix(400).description)
        XCTAssertTrue(r.content.contains("\nsenko_url: senko://"), r.content.suffix(400).description)
        XCTAssertTrue(r.content.hasSuffix("\nUse file_read tool to read the complete output."), r.content.suffix(200).description)
        XCTAssertFalse(r.isError)
    }

    /// "aaab" → "a×3|b": collapses runs of a or b so a failure prints readably.
    static func runs(_ s: String) -> String {
        var out: [String] = [], current: Character?, count = 0, other = ""
        func flush() {
            if let c = current { out.append("\(c)×\(count)") }
            if !other.isEmpty { out.append(other) }
            current = nil; count = 0; other = ""
        }
        for ch in s {
            if ch == "a" || ch == "b" {
                if ch == current { count += 1 } else { flush(); current = ch; count = 1 }
            } else {
                if current != nil { out.append("\(current!)×\(count)"); current = nil; count = 0 }
                other.append(ch)
            }
        }
        flush()
        return out.joined(separator: "|")
    }

    func testOffloadedFullOutputHoldsTheWholeOutput() async throws {
        let r = await run("shell_execute", ["tool_title": "t",
                                            "command": "head -c 10000 /dev/zero | tr '\\0' a; head -c 10000 /dev/zero | tr '\\0' b"])
        XCTAssertTrue(r.content.contains("[OUTPUT TRUNCATED] Full output (20000 chars) saved to: "), r.content.suffix(300).description)
        let marker = try XCTUnwrap(r.content.range(of: "saved to: "))
        let path = String(r.content[marker.upperBound...].prefix(while: { $0 != "\n" }))
        XCTAssertTrue(path.hasPrefix("/var/senko/offloads/shell_execute_"))
        let saved = try await vm.executeCommandWithFullOutput("cat '\(path)'") { _ in }
        XCTAssertEqual(saved.exitCode, 0)
        XCTAssertEqual(Data(saved.output.utf8), Data((String(repeating: "a", count: 10000) + String(repeating: "b", count: 10000)).utf8))
    }

    func testNonZeroExitIsAFailureWithTheFirstLineAsStatus() async {
        let r = await run("shell_execute", ["tool_title": "t", "command": "echo boom; echo second; exit 3"])
        XCTAssertTrue(r.isError)
        XCTAssertTrue(r.content.hasPrefix("boom\nsecond"), r.content)
        XCTAssertEqual(statusLabel(r.block), "failed(boom)")
    }

    func testBlankCommandIsRejectedWithoutLaunching() async {
        let r = await run("shell_execute", ["tool_title": "t", "command": "   "])
        XCTAssertTrue(r.isError)
        XCTAssertTrue(r.content.contains("command"), r.content)
    }

    func testUnknownToolAndPreflightRejection() async {
        let unknown = await run("no_such_tool", ["x": 1])
        XCTAssertTrue(unknown.isError)
        XCTAssertEqual(unknown.content, "Error: Unknown tool 'no_such_tool'")

        let invalid = await run("file_write", ["tool_title": "t", "path": "/var/senko/workspace/x.txt"])
        XCTAssertTrue(invalid.isError)
        XCTAssertTrue(invalid.content.hasPrefix("Error: Tool call rejected before execution."), invalid.content)
        XCTAssertTrue(invalid.content.contains("Tool 'file_write' is missing required parameter(s): content."), invalid.content)
    }

    func testNewFilesAreReportedAsSenkoURLs() async {
        let name = "char-new-\(UUID().uuidString.prefix(6)).txt"
        let r = await run("shell_execute", ["tool_title": "t", "command": "touch /var/senko/workspace/\(name)"])
        XCTAssertTrue(r.content.contains("[senko] New/modified files:\n  senko://workspace/\(name)"), r.content)
    }

    func testOpenURLMarkersAreStrippedFromTheOutput() async {
        let broker = SenkoOpenURLBroker.shared
        let saved = broker.pendingURL
        defer { broker.pendingURL = saved }
        broker.resetRecordLimits()  // one record page opens per window
        let r = await run("shell_execute", ["tool_title": "t",
                                            "command": "printf 'a\\033]1337;SenkoOpenURL=https://example.com/x\\007b\\n'"])
        XCTAssertEqual(r.content.trimmingCharacters(in: .newlines), "ab")
        XCTAssertEqual(broker.pendingURL?.absoluteString, "https://example.com/x")
    }

    // MARK: - Streaming display cap

    func testStreamingDisplayIsCappedToTheTail() async {
        let r = await run("shell_execute", ["tool_title": "t",
                                            "command": "i=0; while [ $i -lt 2000 ]; do printf '%039d\\n' $i; i=$((i+1)); done"])
        let shown = r.block.content
        XCTAssertTrue(shown.hasPrefix("…[output truncated]…\n"), String(shown.prefix(40)))
        XCTAssertLessThanOrEqual(shown.count, 30_000 + "…[output truncated]…\n".count)
        // The live view ends with the command's last line, even when lines were dropped on the way.
        XCTAssertTrue(shown.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("00001999"), String(shown.suffix(60)))
    }

    // MARK: - Delay

    func testDelayCountdownAndStopBeforeLaunch() async throws {
        let marker = "/var/senko/workspace/char-delay-\(UUID().uuidString.prefix(6))"
        let id = "char-delay"
        let (msgIdx, entry) = prepare("shell_execute", ["tool_title": "t", "command": "touch \(marker)", "delay": 2], id: id)
        let block = vm.messages[msgIdx].blocks[0]
        var seen: [String] = []
        let tools = catalogue()
        let budget = AIChatViewModel.BatchImageBudget(initial: 20)
        let started = Date()
        let task = Task { @MainActor in
            await self.vm.executeSingleToolUse(tu: entry, msgIdx: msgIdx, tools: tools, batchBudget: budget)
        }
        var stoppedAt: Date?
        while Date().timeIntervalSince(started) < 4 {
            if seen.last != block.content { seen.append(block.content) }
            if stoppedAt == nil, Date().timeIntervalSince(started) >= 1.4 {
                XCTAssertEqual(vm.toolDelayWaitCount, 1)
                vm.stopCurrentCommand()
                stoppedAt = Date()
            }
            if stoppedAt != nil, block.toolStatus == .cancelled { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let outcome = await task.value
        guard case .toolResult(_, _, let resultText, let isError, _, _, _, _) = outcome.resultPart else { return XCTFail() }
        let latency = Date().timeIntervalSince(try XCTUnwrap(stoppedAt))
        XCTAssertLessThanOrEqual(latency, 0.25, "Stop is honoured within a tick")
        XCTAssertTrue(outcome.cancelled)
        XCTAssertTrue(seen.contains("⏳ Waiting 2s before executing..."), "\(seen)")
        XCTAssertTrue(seen.contains("⏳ Waiting 1s before executing..."), "\(seen)")
        XCTAssertTrue(isError)
        XCTAssertTrue(resultText.hasSuffix(Self.cancelReminder), resultText)
        XCTAssertEqual(block.toolStatus, .cancelled)
        XCTAssertEqual(vm.toolDelayWaitCount, 0)
        vm.commandCancelledByUser = false
        let probe = await run("shell_execute", ["tool_title": "t", "command": "test -e \(marker) && echo yes || echo no"])
        XCTAssertEqual(probe.content.trimmingCharacters(in: .whitespacesAndNewlines), "no", "the process never launched")
    }

    func testLongDelayShowsMinutesAndSeconds() async throws {
        let (msgIdx, entry) = prepare("shell_execute", ["tool_title": "t", "command": "true", "delay": 75], id: "char-long")
        let block = vm.messages[msgIdx].blocks[0]
        let tools = catalogue()
        let budget = AIChatViewModel.BatchImageBudget(initial: 20)
        let task = Task { @MainActor in
            await self.vm.executeSingleToolUse(tu: entry, msgIdx: msgIdx, tools: tools, batchBudget: budget)
        }
        let deadline = Date().addingTimeInterval(2)
        while !block.content.hasPrefix("⏳"), Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(block.content, "⏳ Waiting 1:15 before executing...")
        vm.stopCurrentCommand()
        _ = await task.value
        vm.commandCancelledByUser = false
    }

    func testCancelledBeforeStartReturnsTheReminder() async {
        vm.userDidCancel = true
        let r = await run("shell_execute", ["tool_title": "t", "command": "echo nope"])
        vm.userDidCancel = false
        XCTAssertTrue(r.cancelled)
        XCTAssertTrue(r.isError)
        XCTAssertEqual(r.content, Self.cancelReminder)
        XCTAssertEqual(r.block.content, Self.cancelReminder)
        XCTAssertEqual(statusLabel(r.block), "cancelled")
    }

    // MARK: - read_image

    private func writeImage(width: Int, height: Int) throws -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { ctx in
            UIColor.orange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let name = "char-\(UUID().uuidString.prefix(6)).png"
        let dir = AIChatViewModel.senkoAttachmentsPersistentDir(for: sid)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent(name))
        return "/var/senko/attachments/\(name)"
    }

    private func configureVision(native: Bool, failingGroup: Bool) {
        let apple = G.instance("char-img")
        let keyless = G.instance("char-keyless", type: .anthropic)
        let primary = G.entry(apple, model: "char-img-\(UUID().uuidString.prefix(4))", modality: native ? .vision : .textOnly)
        let describer = G.entry(keyless, model: "char-describer", modality: .vision)
        let main = G.group("Main", members: [primary])
        let vision = G.group("Vision", members: [describer])
        var config = G.config(instances: [apple, keyless], entries: [primary, describer], groups: [main, vision], primary: main.id)
        if failingGroup { config.visionGroupId = vision.id }
        swap?.restore()
        swap = SharedProviderConfigSwap(config)
    }

    func testReadImageNativeVisionAttachesAResizedJPEG() async throws {
        configureVision(native: true, failingGroup: false)
        let path = try writeImage(width: 4000, height: 3000)
        let r = await run("read_image", ["tool_title": "t", "path": path, "prompt": "the colour"])
        XCTAssertFalse(r.isError, r.content)
        let lines = r.content.components(separatedBy: "\n")
        XCTAssertTrue(lines.contains("Path: \(path)"), r.content)
        XCTAssertTrue(lines.contains { $0.hasPrefix("Original: 4000x3000, ") }, r.content)
        XCTAssertTrue(lines.contains("Resized for analysis: 2000x1500"), r.content)
        XCTAssertTrue(lines.contains("MIME: image/jpeg"), r.content)
        XCTAssertTrue(lines.contains("Requested focus: the colour"), r.content)
        let data = try XCTUnwrap(r.imageData)
        let image = try XCTUnwrap(UIImage(data: data))
        XCTAssertEqual(image.size.width * image.scale, 2000)
    }

    func testReadImageSmallImageHasNoResizeLine() async throws {
        configureVision(native: true, failingGroup: false)
        let path = try writeImage(width: 40, height: 30)
        let r = await run("read_image", ["tool_title": "t", "path": path])
        XCTAssertFalse(r.content.contains("Resized for analysis"), r.content)
        XCTAssertFalse(r.content.contains("Requested focus"), r.content)
        XCTAssertNotNil(r.imageData)
    }

    func testReadImageOverTheBatchBudgetGetsAPlaceholder() async throws {
        configureVision(native: true, failingGroup: false)
        let path = try writeImage(width: 40, height: 30)
        let r = await run("read_image", ["tool_title": "t", "path": path], budget: 0)
        XCTAssertNil(r.imageData, "a declined slot drops the bytes")
        XCTAssertFalse(r.isError)
        XCTAssertTrue(r.content.contains("\n\n"), "the placeholder is appended after a blank line: \(r.content)")
    }

    func testReadImageViaAFailingVisionGroupIsASuccessfulFailureText() async throws {
        configureVision(native: false, failingGroup: true)
        let path = try writeImage(width: 40, height: 30)
        let r = await run("read_image", ["tool_title": "t", "path": path, "prompt": "anything"])
        XCTAssertFalse(r.isError, "describe failures are reported, not retried: \(r.content)")
        XCTAssertNil(r.imageData)
        XCTAssertTrue(r.content.hasPrefix("Successfully read image") || r.content.contains("Path: \(path)"), r.content)
        XCTAssertTrue(r.content.contains(VisionGroupResolver.failureText("").prefix(20)), r.content)
    }

    func testReadImageOfAMissingFileFails() async {
        configureVision(native: true, failingGroup: false)
        let r = await run("read_image", ["tool_title": "t", "path": "/var/senko/attachments/missing-\(UUID().uuidString).png"])
        XCTAssertTrue(r.isError)
        XCTAssertTrue(r.content.hasPrefix("Could not read image at '") || r.content.contains("Could not read image at '"), r.content)
    }
}
