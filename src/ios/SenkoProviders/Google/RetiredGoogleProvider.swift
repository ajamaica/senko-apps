import Foundation

/// Old Antigravity entries remain readable, but cannot start a network request.
final class RetiredGoogleProvider: LLMProvider, AgentProvider {
    let model: LLMModel
    var name: String { model.provider }
    let defaultMaxTokens = 16384
    var sendsDataToThirdParty: Bool { false }
    init(model: LLMModel) { self.model = model }

    func sendMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int, temperature: Double?) async throws -> LLMResponse {
        throw GoogleSignInRetirement.error
    }
    func streamMessage(messages: [LLMMessage], systemPrompt: String?, maxTokens: Int, temperature: Double?) async throws -> AsyncThrowingStream<LLMStreamChunk, Error> {
        throw GoogleSignInRetirement.error
    }
    func streamAgentMessageClamped(messages: [AgentMessage], systemPrompt: String?, tools: [AgentToolDefinition],
                                   maxTokens: Int, thinkingLevel: ThinkingLevel) async throws -> AsyncThrowingStream<AgentStreamEvent, Error> {
        throw GoogleSignInRetirement.error
    }
}
