import Foundation
import UIKit

private let conversationStreamLog = AppLogger(category: "AIChatVM")

extension AIChatViewModel {
    typealias StreamResult = TurnStreamResult

    nonisolated func processStreamEvents(stream: AsyncThrowingStream<AgentStreamEvent, Error>, msgIdx: Int,
                                         provider: any AgentProvider) async throws -> StreamResult {
        let session = await MainActor.run { sessionId ?? "nil" }
        let diagnostics = StreamDiagnostics(session: session, provider: provider.name, model: provider.model.id,
                                            appState: { await Self.diagAppStateName() })
        return try await StreamConsumer(sink: ConversationStreamSink(viewModel: self, messageIndex: msgIdx, provider: provider),
                                        diagnostics: diagnostics).consume(stream)
    }

    /// Built once: every stream's diagnostic lines stamp several times.
    private nonisolated static let diagClock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    nonisolated static func diagTimestamp(_ date: Date) -> String {
        diagClock.string(from: date)
    }

    static func diagAppStateName() -> String {
        switch UIApplication.shared.applicationState {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
    }

    nonisolated static func diagEventName(_ event: AgentStreamEvent) -> String {
        switch event {
        case .contentBlockStart(.text): return "contentBlockStart(text)"
        case .contentBlockStart(.toolUse(_, let name)): return "contentBlockStart(tool:\(name))"
        case .textDelta: return "textDelta"
        case .toolInputDelta(let name, _, _): return "toolInputDelta(\(name))"
        case .toolCallComplete(_, let name, _, _): return "toolCallComplete(\(name))"
        case .thinkingDelta: return "thinkingDelta"
        case .reasoningContent: return "reasoningContent"
        case .reasoningEcho: return "reasoningEcho"
        case .usage: return "usage"
        case .done(let reason): return "done(\(reason))"
        }
    }

    nonisolated static func splitIntoSpeechSegments(_ text: String) -> [String] { SpeechSegmenter.segments(of: text) }
    func formatBytes(_ bytes: Int) -> String { ToolInputPreviewParser.formatBytes(bytes) }

    func parseToolInput(from json: String) -> (command: String, timeout: TimeInterval, delay: TimeInterval) {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = object["command"] as? String else { return ("", defaultCommandTimeout, 0) }
        return (command, object["timeout"] as? Double ?? defaultCommandTimeout, object["delay"] as? Double ?? 0)
    }
}

private struct ConversationStreamSink: StreamEffectSink {
    let viewModel: AIChatViewModel
    let messageIndex: Int
    let provider: any AgentProvider

    func perform(_ effect: StreamEffect) async -> StreamAnswer? {
        // Parsing can be expensive; every text-render path prepares it before
        // entering the main actor, including the final flush before a tool.
        let text: String?
        switch effect {
        case .pushTextBeforeTool(_, let value), .pushStreamingText(_, let value), .pushFinalText(_, let value): text = value
        case .completeTool(let completion): text = completion.textFlush?.text
        default: text = nil
        }
        let parsed = text.map { MarkdownContent(prepareMarkdownForRender($0)) }
        let answer = await MainActor.run { apply(effect, parsed: parsed) }
        if case .pushTextBeforeTool = effect { await Task.yield() }
        return answer
    }

    @MainActor private func apply(_ effect: StreamEffect, parsed: MarkdownContent?) -> StreamAnswer? {
        let vm = viewModel
        guard vm.messages.indices.contains(messageIndex) else { return nil }
        let message = vm.messages[messageIndex]
        func block(_ index: Int) -> AssistantBlock? {
            message.blocks.indices.contains(index) ? message.blocks[index] : nil
        }
        func append(_ kind: AssistantBlockKind) -> StreamAnswer {
            message.blocks.append(AssistantBlock(kind: kind, content: ""))
            vm.publishUnlessTransitioning()
            return .block(message.blocks.count - 1)
        }
        func renderImmediately(_ index: Int, _ text: String) {
            guard let target = block(index) else { return }
            let empty = target.content.isEmpty
            target.content = text
            target.cachedMarkdown = parsed
            vm.cacheAttributedString(for: target)
            vm.publishUnlessTransitioning()
            if empty && !text.isEmpty { vm.blockContentFilledSignal.send((messageId: message.id, blockId: target.id)) }
        }
        switch effect {
        case .dismissAwaitingIndicator:
            message.isAwaitingModelResponse = false
        case .openTextBlock:
            return append(.text)
        case .openThinkingBlock:
            return append(.thinking)
        case .sealThinkingBlock(let index):
            block(index)?.flushThinkingBuffer()
        case .pushTextBeforeTool(let index, let text):
            renderImmediately(index, text)
        case .pushStreamingText(let index, let text):
            vm.setStreamingTextBlockContent(msgIdx: messageIndex, blockIdx: index, text: text, parsedMarkdown: parsed,
                                            cacheAttributedString: false, requestScroll: true)
        case .pushFinalText(let index, let text):
            vm.setStreamingTextBlockContent(msgIdx: messageIndex, blockIdx: index, text: text, parsedMarkdown: parsed,
                                            cacheAttributedString: true, requestScroll: false)
        case .openToolBlock(let start):
            if start.id != start.rawId { conversationStreamLog.warning("Stream renamed duplicate tool id \(start.rawId) to \(start.id)") }
            #if DEBUG
            if message.blocks.contains(where: { $0.toolUseId == start.id }) {
                conversationStreamLog.error("Stream tool block id collision: \(start.id)")
            }
            #endif
            let target = AssistantBlock(kind: start.kind, content: "", toolStatus: .streaming(bytes: 0), toolUseId: start.id)
            target.toolStartTime = Date()
            message.blocks.append(target)
            vm.publishUnlessTransitioning()
            vm.scrollToBottomSignal.send()
        case .previewTool(let preview):
            let target = preview.toolId.flatMap { id in message.blocks.last(where: { $0.toolUseId == id }) }
                ?? message.blocks.last(where: { $0.toolStatus != nil })
            guard let target else { return .previewApplied(false) }
            if let kind = preview.kind { target.kind = kind }
            if let value = preview.preview { target.content = value }
            let firstSummary = target.toolSummary == nil && preview.summary != nil
            if let summary = preview.summary { target.toolSummary = summary }
            target.streamingFileContent = preview.streamingFileContent
            target.toolStatus = .streaming(bytes: preview.byteCount)
            if preview.name == "browser_use" {
                target.browserURL = preview.partialURL ?? vm.browserTabPool.activeManager?.currentURL
            }
            if firstSummary { vm.publishUnlessTransitioning() }
            if preview.scroll { vm.scrollToBottomSignal.send() }
            return .previewApplied(true)
        case .completeTool(let completion):
            guard let index = message.blocks.lastIndex(where: { $0.toolUseId == completion.id })
                    ?? message.blocks.lastIndex(where: { $0.toolStatus != nil })
                    ?? message.blocks.indices.last else { return .block(nil) }
            let target = message.blocks[index]
            target.content = completion.preview
            target.toolStatus = .running
            target.streamingFileContent = nil
            target.kind = StreamEventReducer.streamingKind(for: completion.name, field: { completion.args[$0] as? String })
                ?? StreamEventReducer.placeholderKind(for: completion.name)
            if completion.name == "browser_use" {
                target.browserURL = completion.args["url"] as? String ?? vm.browserTabPool.activeManager?.currentURL
            }
            if let data = try? JSONSerialization.data(withJSONObject: completion.args, options: [.sortedKeys]) {
                target.toolInputArgs = String(data: data, encoding: .utf8)
            }
            if let title = completion.args["tool_title"] as? String { target.toolSummary = title }
            let description = ToolStatusLine.description(target)
            if let session = vm.sessionId, !vm.isEmbedded {
                SessionActivityTracker.shared.updateToolInfo(sessionId: session, toolName: ToolStatusLine.name(target.kind), toolStatus: description)
            }
            if vm.speakEnabled {
                if !completion.unspokenText.isEmpty { vm.replySpeech.enqueue(completion.unspokenText) }
                vm.replySpeech.enqueue(ToolInputPreviewParser.announcement(tool: completion.name, args: completion.args, title: target.toolSummary))
            }
            vm.scrollToBottomSignal.send()
            if let flush = completion.textFlush {
                vm.setStreamingTextBlockContent(msgIdx: messageIndex, blockIdx: flush.block, text: flush.text,
                    parsedMarkdown: parsed, cacheAttributedString: true, requestScroll: false)
            }
            return .block(index)
        case .recordToolMetadata(let id, let metadata):
            (provider as? any ToolCallMetadataRecording)?.recordToolCallMetadata(id: id, metadata: metadata)
        case .appendThinking(let index, let text):
            block(index)?.appendThinkingDelta(text)
        case .publishThinking(let index):
            guard let target = block(index) else { return nil }
            target.flushThinkingBuffer()
            vm.publishUnlessTransitioning()
            vm.followBottomIfNearBottom()
        case .setThinkingContent(let index, let text):
            block(index)?.content = text
        case .askSpeechEnabled:
            return .speechEnabled(vm.speakEnabled)
        case .clearPreviousSpeech:
            vm.replySpeech.clearPreviousTurnOnce()
        case .feedSpeech(let text, let force):
            let remaining = vm.replySpeech.feed(text, force: force)
            return force ? nil : .speechLeftover(remaining)
        }
        return nil
    }
}
