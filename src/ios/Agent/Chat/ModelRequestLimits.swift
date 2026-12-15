import UIKit

extension AIChatViewModel {
    func ensureKernelBooted() {
        guard kernelStatus == .notBooted else { return }
        kernelStatus = .booting
        Task {
            if !SandboxKernel.shared.isBooted {
                guard await RuntimeBoot.ensureBooted() else {
                    kernelStatus = .failed(RuntimeBoot.lastFailure ?? AppLocalized("Kernel boot failed"))
                    return
                }
            }
            MirrorSpeedTestViewModel.shared.autoDetectOnceIfNeeded()
            kernelStatus = .booted
        }
    }

    /// Characters one tool result may bring into the conversation, for the
    /// window of the model serving the chat: `kMaxToolResultChars`, less on
    /// a small window (`ContextPolicy.toolResultCharacters`). The full output
    /// is saved beside the cut one either way.
    var toolResultCharacterLimit: Int {
        guard let entry = resolveCurrentEntry() else { return Self.kMaxToolResultChars }
        return ContextPolicy.toolResultCharacters(contextWindow: effectiveContextWindow(for: entry.model))
    }

    func effectiveContextWindow(for model: LLMModel) -> Int {
        let store = ProviderConfigStore.shared
        if let sessionId, let binding = store.binding(for: sessionId),
           case .group(let id, _) = binding.primarySource,
           let limit = store.group(for: id)?.contextLimitTokens, limit < Int.max {
            return limit
        }
        return model.contextWindowTokens
    }

    static let globalMaxTokensCeiling = OutputTokenBudget.ceiling

    func dynamicMaxTokens(provider: any AgentProvider, model: LLMModel, lastContextTokens: Int) -> Int {
        OutputTokenBudget.maxTokens(modelCap: model.maxOutputTokens, providerDefault: provider.defaultMaxTokens,
                                   window: effectiveContextWindow(for: model)) {
            max(lastContextTokens, measuredContextTokens())
        }
    }

    nonisolated static func resizedImageData(_ data: Data, maxLongEdge: CGFloat = 2000) -> Data? {
        ImageReencoder.shrunk(data, maxEdge: maxLongEdge)
    }

    nonisolated static func compressedImageDataUnderBudget(_ data: Data, targetMaxBytes: Int) -> (data: Data, didCompress: Bool) {
        ImageReencoder.underBudget(data, limit: targetMaxBytes)
    }

    nonisolated static func downsampledCameraJPEG(_ image: UIImage, maxLongEdge: CGFloat = 2560, quality: CGFloat = 0.82) -> Data? {
        ImageReencoder.camera(image, maxEdge: maxLongEdge, quality: quality)
    }
}
