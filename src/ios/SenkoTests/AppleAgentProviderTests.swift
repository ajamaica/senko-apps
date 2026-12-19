import XCTest
import FoundationModels
import UIKit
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

    private func samplePNGData() throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format)
        let image = renderer.image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        return try XCTUnwrap(image.pngData())
    }

    func testVisionModelEncodesUserAndToolImagesIntoTranscript() throws {
        let png = try samplePNGData()
        let messages = [
            AgentMessage(role: .user, parts: [.text("Describe this"), .imageData(data: png, mimeType: "image/png")]),
            AgentMessage(role: .assistant, parts: [.toolUse(id: "t1", name: "shell_execute", input: ["command": "capture"])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "t1", name: "shell_execute", content: "Captured", isError: false, imageData: png, imageMimeType: "image/png")]),
        ]
        let transcript = try AppleAgentProvider.transcript(messages: messages, instructions: "SYS", tools: [], supportsVision: true)
        XCTAssertEqual(transcript.count, 4)
        guard case .prompt(let promptEntry) = transcript[1],
              case .toolOutput(let outputEntry) = transcript[3] else {
            return XCTFail("Expected prompt and toolOutput entries")
        }
        XCTAssertEqual(promptEntry.segments.count, 2)
        guard case .attachment(let userAttachment) = promptEntry.segments[1],
              case .image(let userImage) = userAttachment.content else {
            return XCTFail("User image attachment missing")
        }
        XCTAssertEqual(userImage.cgImage.width, 4)

        XCTAssertEqual(outputEntry.segments.count, 2)
        guard case .attachment(let toolAttachment) = outputEntry.segments[1],
              case .image(let toolImage) = toolAttachment.content else {
            return XCTFail("Tool result image attachment missing")
        }
        XCTAssertEqual(toolImage.cgImage.height, 4)
    }

    func testInvalidImageBytesThrowEvenWhenVisionIsEnabled() {
        let history = [AgentMessage(role: .user, parts: [.imageData(data: Data([0, 1, 2, 3]), mimeType: "image/png")])]
        XCTAssertThrowsError(try AppleAgentProvider.transcript(messages: history, instructions: nil, tools: [], supportsVision: true))
    }

    func testTakePromptValueConsumesTrailingPromptWithImageAttachment() throws {
        let png = try samplePNGData()
        let messages = [AgentMessage(role: .user, parts: [.text("What is here?"), .imageData(data: png, mimeType: "image/png")])]
        var transcript = try AppleAgentProvider.transcript(messages: messages, instructions: "SYS", tools: [], supportsVision: true)
        XCTAssertEqual(transcript.count, 2)
        _ = AppleAgentProvider.takePromptValue(from: &transcript, messages: messages)
        XCTAssertEqual(transcript.count, 1, "Trailing prompt should be consumed from transcript")
    }

    func testModalityReflectsVisionCapability() {
        let visionModality = AppleAI.modality(for: LanguageModelCapabilities([.vision, .toolCalling]))
        XCTAssertTrue(visionModality.contains(.imageInput))
        XCTAssertTrue(visionModality.contains(.textInput))
        XCTAssertTrue(visionModality.contains(.textOutput))
        XCTAssertFalse(visionModality.contains(.pdfInput))

        let textModality = AppleAI.modality(for: LanguageModelCapabilities([.toolCalling]))
        XCTAssertEqual(textModality, .textOnly)
    }

    func testIOS27FoundationModelsErrorsMapToActionableSenkoErrors() async {
        let contextErr = LanguageModelError.contextSizeExceeded(.init(contextSize: 8192, tokenCount: 9000, debugDescription: "too big", metadata: [:]))
        let mappedContext = await AppleAgentProvider.mapError(contextErr)
        XCTAssertEqual((mappedContext as? LLMError)?.isContextTooLarge, true,
                       "contextSizeExceeded must map to an LLMError with isContextTooLarge for compaction")

        let refusal = LanguageModelError.refusal(.init(explanation: "Cannot assist with that.", debugDescription: "refused", metadata: [:]))
        let mappedRefusal = await AppleAgentProvider.mapError(refusal) as? AppleProviderError
        XCTAssertEqual(mappedRefusal?.message, "Cannot assist with that.")

        let guardrail = LanguageModelError.guardrailViolation(.init(debugDescription: "safety", metadata: [:]))
        let mappedGuardrail = await AppleAgentProvider.mapError(guardrail)
        XCTAssertTrue(mappedGuardrail is AppleProviderError)

        let rateLimited = LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "limited", metadata: [:]))
        let mappedRate = await AppleAgentProvider.mapError(rateLimited)
        XCTAssertTrue(mappedRate is AppleProviderError)

        let timeout = LanguageModelError.timeout(.init(debugDescription: "timed out", metadata: [:]))
        let mappedTimeout = await AppleAgentProvider.mapError(timeout)
        XCTAssertTrue(mappedTimeout is AppleProviderError)

        let cloudQuota = PrivateCloudComputeLanguageModel.Error.quotaLimitReached(.init(debugDescription: "quota"))
        let mappedQuota = await AppleAgentProvider.mapError(cloudQuota)
        XCTAssertTrue(mappedQuota is AppleProviderError)

        let cloudNetwork = PrivateCloudComputeLanguageModel.Error.networkFailure(.init(debugDescription: "offline"))
        let mappedNetwork = await AppleAgentProvider.mapError(cloudNetwork)
        XCTAssertTrue(mappedNetwork is AppleProviderError)

        let cloudUnavailable = PrivateCloudComputeLanguageModel.Error.serviceUnavailable(.init(debugDescription: "down"))
        let mappedUnavailable = await AppleAgentProvider.mapError(cloudUnavailable)
        XCTAssertTrue(mappedUnavailable is AppleProviderError)

        let assets = SystemLanguageModel.Error.assetsUnavailable(.init(debugDescription: "downloading"))
        let mappedAssets = await AppleAgentProvider.mapError(assets)
        XCTAssertTrue(mappedAssets is AppleProviderError)

        let mappedConcurrent = await AppleAgentProvider.mapError(LanguageModelSession.Error.concurrentRequests)
        XCTAssertTrue(mappedConcurrent is AppleProviderError)
    }

    func testVisualIntelligenceQueryRanksAndDeduplicatesMatchingSessions() {
        let now = Date()
        let sessions = [
            ChatSession(id: "s1", title: "Espresso machine guide", modelId: "senko-default", createdAt: now, updatedAt: now),
            ChatSession(id: "s2", title: "Coffee beans roast notes", modelId: "senko-default", createdAt: now, updatedAt: now),
            ChatSession(id: "s3", title: "Tax receipts 2026", modelId: "senko-default", createdAt: now, updatedAt: now),
        ]
        let ranked = SenkoVisualIntelligenceMatcher.rankSessions(sessions, labels: ["espresso", "coffee", "espresso"])
        XCTAssertEqual(ranked.map(\.id), ["s1", "s2"])
        XCTAssertTrue(SenkoVisualIntelligenceMatcher.rankSessions(sessions, labels: ["   "]).isEmpty)
    }
}
