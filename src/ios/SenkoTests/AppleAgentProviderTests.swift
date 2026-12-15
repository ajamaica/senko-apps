import XCTest
import FoundationModels
@testable import Senko

final class AppleAgentProviderTests: XCTestCase {
    func testTranscriptPreservesRolesAndCompletedToolResults() throws {
        let messages = [
            AgentMessage(role: .user, parts: [.text("Create a reminder")]),
            AgentMessage(role: .assistant, parts: [.toolUse(id: "write-1", name: "shell_execute", input: ["command": "example"])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "write-1", name: "shell_execute", content: "Created reminder R123", isError: false)])
        ]
        let transcript = try AppleAgentProvider.transcript(messages: messages, instructions: "Trusted instructions", tools: [])
        XCTAssertEqual(transcript.count, 4)
        guard case .instructions(let instruction) = transcript[0],
              case .prompt = transcript[1],
              case .toolCalls(let calls) = transcript[2],
              case .toolOutput(let output) = transcript[3] else { return XCTFail("Roles were not preserved") }
        XCTAssertEqual(instruction.segments.count, 1)
        XCTAssertEqual(calls.first?.id, "write-1")
        XCTAssertEqual(output.id, "write-1")
        guard case .text(let text) = output.segments[0] else { return XCTFail("Missing result") }
        XCTAssertEqual(text.content, "Created reminder R123")
    }

    func testImagesAreRejectedRatherThanSilentlyOmitted() {
        let history = [AgentMessage(role: .user, parts: [.imageData(data: Data([0]), mimeType: "image/png")])]
        XCTAssertThrowsError(try AppleAgentProvider.transcript(messages: history, instructions: nil, tools: []))
    }

    func testInterruptedToolArgumentsAreNotReplayed() throws {
        var interrupted = AgentMessage(role: .assistant, parts: [.toolUse(id: "partial", name: "shell_execute", input: [:])])
        interrupted.isInterrupted = true
        let transcript = try AppleAgentProvider.transcript(messages: [interrupted], instructions: nil, tools: [])
        XCTAssertEqual(transcript.count, 1)
    }

    func testToolCallbackHandsOffWithoutExecuting() async throws {
        let pending = ApplePendingCalls()
        let bridge = try AppleToolBridge(AgentToolDefinition(name: "shell_execute", description: "Run a command", parameters: ["command": .init(type: .string, description: "Command")], required: ["command"]), pending: pending)
        do {
            _ = try await bridge.call(arguments: GeneratedContent(json: "{\"command\":\"do-not-execute\"}"))
            XCTFail("Callback must stop the SDK at the tool boundary")
        } catch is AppleToolHandoff {} catch { XCTFail("Unexpected error: \(error)") }
        let calls = await pending.snapshot()
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].name, "shell_execute")
        XCTAssertTrue(calls[0].json.contains("do-not-execute"))
    }

    func testCancelledToolDoesNotQueueAnAction() async throws {
        let pending = ApplePendingCalls()
        let bridge = try AppleToolBridge(AgentToolDefinition(name: "write", description: "Write", parameters: [:], required: []), pending: pending)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await bridge.call(arguments: GeneratedContent(json: "{}"))
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        let calls = await pending.snapshot()
        XCTAssertTrue(calls.isEmpty)
    }

    func testCompactToolsRetainRequiredFieldsAndExcludeUnadvertisedTools() {
        let tools = ["shell_execute", "file_read", "file_write", "browser_use", "memory_write", "memory_get"].map {
            AgentToolDefinition(name: $0, description: "Description", parameters: ["tool_title": .init(type: .string, description: "A title.")], required: ["tool_title"])
        }
        let compact = AppleAI.compactTools(tools)
        XCTAssertEqual(compact.map(\.name), ["shell_execute", "file_read", "file_write", "memory_write", "memory_get"])
        XCTAssertTrue(compact.allSatisfy { $0.required == ["tool_title"] && $0.parameters["tool_title"] != nil })
    }

    func testOnlyOnDeviceModelsSkipTheNetworkRetryLoop() {
        XCTAssertTrue(AppleAI.runsOnDevice(AppleAI.localID))
        XCTAssertTrue(AppleAI.runsOnDevice(LocalModelCatalog.idPrefix + "example"))
        XCTAssertFalse(AppleAI.runsOnDevice(AppleAI.cloudID))
        XCTAssertFalse(AppleAI.runsOnDevice("claude-haiku-4-5"))
    }

    func testUnapprovedBuildDoesNotAdvertiseCloud() {
        #if !SENKO_PRIVATE_CLOUD_COMPUTE
        XCTAssertFalse(AppleAI.hasCloudEntitlement)
        XCTAssertFalse(AppleAI.models.contains { $0.id == AppleAI.cloudID })
        XCTAssertNotNil(AppleAI.unavailableReason(for: AppleAI.cloudID))
        #endif
    }

    func testTheContinuationRepeatsTheRequestTheResultsWereFor() {
        let result = AgentContentPart.toolResult(id: "1", name: "shell_execute", content: "{}", isError: false,
                                                 imageData: nil, imageMimeType: nil, pageURL: nil, imageLinuxPath: nil)
        let turn = [
            AgentMessage(role: .user, parts: [.text("What's the weather in Paris?")]),
            AgentMessage(role: .assistant, parts: [.text("Cloudy.")]),
            AgentMessage(role: .user, parts: [.text("Tell me a short joke")]),
            AgentMessage(role: .assistant, parts: [.toolUse(id: "1", name: "shell_execute", input: ["command": "date"])]),
            AgentMessage(role: .user, parts: [result]),
        ]
        let prompt = AppleAgentProvider.continuation(for: turn)
        XCTAssertTrue(prompt.hasPrefix(AppleAgentProvider.continuePrompt))
        XCTAssertTrue(prompt.contains("\"Tell me a short joke\""), "The latest request, not an earlier one")
        XCTAssertFalse(prompt.contains("Paris"))
        XCTAssertEqual(AppleAgentProvider.continuation(for: [AgentMessage(role: .user, parts: [result])]), AppleAgentProvider.continuePrompt)
    }

    func testTheContinuationQuotesOnlyTheUsersOwnWords() {
        // As Senko builds it: the recap is a part of its own ahead of the user's text.
        let recap = AgentContentPart.text(CompactionMath.wrappedSummary("Earlier we looked at the weather in Paris."))
        let withRequest = AppleAgentProvider.continuation(for: [AgentMessage(role: .user, parts: [recap, .text("Tell me a short joke")])])
        XCTAssertTrue(withRequest.contains("\"Tell me a short joke\""))
        XCTAssertFalse(withRequest.contains("Paris"), "A recap of the compacted chat is not the request")
        XCTAssertEqual(AppleAgentProvider.continuation(for: [AgentMessage(role: .user, parts: [recap])]), AppleAgentProvider.continuePrompt,
                       "Nothing of the user's to quote")

        let earlier = AgentMessage(role: .user, parts: [.text("Fix the report")])
        let continuing = AgentMessage(role: .user, parts: [.text(CompactionMath.wrappedSummary("Half done.", continuing: true))])
        XCTAssertTrue(AppleAgentProvider.continuation(for: [earlier, continuing]).contains("\"Fix the report\""),
                      "A recap after the request points back to it")

        let tagged = "Compare the file with this: <system-reminder>example</system-reminder> and tell me"
        XCTAssertTrue(AppleAgentProvider.continuation(for: [AgentMessage(role: .user, parts: [.text(tagged)])]).contains("<system-reminder>example</system-reminder>"),
                      "Tags inside what the user wrote are theirs")
    }

    func testOnlyTheOnDeviceModelIsToldTheRequestAgain() throws {
        let result = AgentContentPart.toolResult(id: "1", name: "shell_execute", content: "{}", isError: false,
                                                 imageData: nil, imageMimeType: nil, pageURL: nil, imageLinuxPath: nil)
        let turn = [
            AgentMessage(role: .user, parts: [.text("Compare these in detail")]),
            AgentMessage(role: .assistant, parts: [.toolUse(id: "1", name: "shell_execute", input: ["command": "date"])]),
            AgentMessage(role: .user, parts: [result]),
        ]
        var cloud = try AppleAgentProvider.transcript(messages: turn, instructions: "SYS", tools: [])
        XCTAssertEqual(AppleAgentProvider.takePrompt(from: &cloud, messages: turn), AppleAgentProvider.continuePrompt)
        var local = try AppleAgentProvider.transcript(messages: turn, instructions: "SYS", tools: [])
        XCTAssertTrue(AppleAgentProvider.takePrompt(from: &local, messages: turn, restatingRequest: true).contains("Compare these in detail"))
    }
}
