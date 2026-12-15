import Foundation

/// One finished segment on its way to a recognizer. Language and on-device choice are fixed at hand-off.
struct VoiceRecognitionAudio: Sendable {
    let data: Data
    let language: String
    let onDevice: Bool?
}

/// One place a segment can go. The ordered list is fixed at hand-off; `connect` runs when the route's turn comes
/// and is nil when no provider can be built right now.
struct VoiceRecognizerRoute {
    typealias Transcribe = @Sendable (VoiceRecognitionAudio) async throws -> String

    let id: String
    let isSystem: Bool
    /// The model id handed to the provider, nil for the system recognizer's default.
    let model: String?
    let connect: @MainActor () -> Transcribe?
}

enum VoiceRecognitionError: LocalizedError {
    case noUsableProvider

    var errorDescription: String? { AppLocalized("No voice recognizer is available") }
}

enum VoiceRecognitionRoutes {
    @MainActor
    static func candidates(loadBalanceSeed seed: Int) -> [VoiceRecognizerRoute] {
        VoiceProviderResolver.resolvedInputCandidates(loadBalanceSeed: seed).map { entry in
            VoiceRecognizerRoute(id: entry.id, isSystem: VoiceProviderResolver.isSystemEntry(entry.id), model: entry.model.id) {
                guard let provider = VoiceProviderResolver.inputProvider(for: entry) else { return nil }
                return transcribe(with: provider, model: entry.model)
            }
        }
    }

    /// The system recognizer: what runs when no group or override names another one.
    @MainActor
    static func system() -> VoiceRecognizerRoute {
        VoiceRecognizerRoute(id: VoiceProviderResolver.systemEntryId, isSystem: true, model: nil) {
            transcribe(with: SystemVoiceProvider.shared, model: nil)
        }
    }

    @MainActor
    static func onDevicePreference() -> Bool? {
        switch VoiceProviderResolver.resolvedSystemInputMode() {
        case .offline: true
        case .online: false
        case .auto: nil
        }
    }

    private static func transcribe(with provider: any VoiceInputCapable, model: LLMModel?) -> VoiceRecognizerRoute.Transcribe {
        return { audio in
            try await AIDataSharingConsent.require(forVoice: provider)
            // Consent can wait on a person; audio must not leave after a cancel that happened meanwhile.
            try Task.checkCancellation()
            let request = VoiceInputRequest(audioData: audio.data, model: model?.id, language: audio.language,
                                            resolvedModel: model, onDeviceRecognition: audio.onDevice)
            return try await provider.transcribe(request).text
        }
    }

    /// Tries `routes` in order, building each route's provider only when its turn comes, so a segment the first
    /// route answers costs one provider. A consent refusal, a provider error or a route that can't be built moves
    /// on to the next one; a cancel ends the run. With no candidates at all the system recognizer gets one attempt.
    @MainActor
    static func recognize(_ audio: VoiceRecognitionAudio, routes: [VoiceRecognizerRoute],
                          system: VoiceRecognizerRoute?) async throws -> (text: String, routeId: String?) {
        if let system {
            guard let transcribe = system.connect() else { throw VoiceRecognitionError.noUsableProvider }
            return (try await transcribe(audio), nil)
        }
        var lastError: (any Error)?
        for route in routes {
            try Task.checkCancellation()
            guard let transcribe = route.connect() else { continue }
            do {
                return (try await transcribe(audio), route.id)
            } catch {
                if Task.isCancelled || isCancellation(error) { throw error }
                lastError = error
            }
        }
        throw lastError ?? VoiceRecognitionError.noUsableProvider
    }

    static func isCancellation(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// Network failures worth one more try with the same audio.
    static func isTransient(_ error: any Error) -> Bool {
        let error = error as NSError
        guard error.domain == NSURLErrorDomain else { return false }
        return [NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet, NSURLErrorTimedOut,
                NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed].contains(error.code)
    }
}
