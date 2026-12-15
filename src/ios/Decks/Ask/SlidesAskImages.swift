import Foundation
import UIKit

/// Where senko_image gets its picture (spec §3.1): the managed `senko-image` model, or a fake in tests.
/// Android twin: decks/ask/SlidesAskImages.kt.
protocol SlidesImageGenerator: Sendable {
    /// PNG, JPEG or WebP bytes showing `prompt`. Cancelling the calling task cancels the request.
    @MainActor
    func generate(prompt: String, size: String, quality: String) async throws -> Data
}

enum SlidesAskImageError: LocalizedError, Equatable {
    /// No Senko account image model is set up (no managed `senko-image` entry).
    case unavailable
    /// The service answered without a picture.
    case empty

    var errorDescription: String? {
        switch self {
        case .unavailable: SlidesAsk.Refusal.imageUnavailable
        case .empty: AppLocalized("Senko Images answered without a picture.")
        }
    }
}

/// The managed `senko-image` path the chat reaches through `senko-model-use` (spec §3.1; Global Constraints): the Senko
/// account's image entry, LLMProviderFactory.makeManagedProvider and OpenAIProvider.generateImage, which goes through
/// SenkoManagedMedia.request with its consent, account and billing rules. No other provider. One call per senko_image
/// call: nothing here retries, so a picture is never asked for (or billed) twice.
struct ManagedSlidesImageGenerator: SlidesImageGenerator {
    /// The managed image model's entry; nil without a Senko account image model.
    var entry: @MainActor @Sendable () -> ModelEntry? = { ManagedSlidesImageGenerator.managedEntry() }
    /// The request itself: the managed provider's generateImage (tests replace it; it never runs in tests).
    var request: @MainActor @Sendable (_ model: LLMModel, _ prompt: String, _ size: String, _ quality: String) async throws -> LLMResponse = {
        model, prompt, size, quality in
        try await LLMProviderFactory.makeManagedProvider(model: model).generateImage(prompt: prompt, n: 1, size: size, quality: quality)
    }

    @MainActor
    static func managedEntry(store: ProviderConfigStore? = nil) -> ModelEntry? {
        // Not a `.shared` default argument: that is evaluated outside the main actor (a Swift 6 error).
        let store = store ?? .shared
        return store.config.modelEntries.first {
            $0.providerInstanceId == SenkoManaged.instanceID
                && $0.model.capabilities.supportedModalities.contains(.imageOutput)
                && store.instance(for: $0.providerInstanceId)?.isEnabled == true
        }
    }

    @MainActor
    func generate(prompt: String, size: String, quality: String) async throws -> Data {
        guard let entry = entry() else { throw SlidesAskImageError.unavailable }
        let response: LLMResponse
        do {
            response = try await request(entry.model, prompt, size, quality)
        } catch SenkoAccountError.unavailable {
            // A build without Senko access (SenkoManagedMedia.request: no base URL) has no picture to offer
            // (Task 10 review #6; Android maps its unconfigured build the same way).
            throw SlidesAskImageError.unavailable
        }
        guard let picture = response.mediaAttachments.first(where: { $0.type == .image }), !picture.data.isEmpty else {
            throw SlidesAskImageError.empty
        }
        return picture.data
    }
}

#if DEBUG
/// What a ScriptedSlidesImageGenerator was asked for.
@MainActor
final class SlidesAskImageRequests: @unchecked Sendable {
    private(set) var all: [(prompt: String, size: String, quality: String)] = []
    func append(_ prompt: String, _ size: String, _ quality: String) { all.append((prompt, size, quality)) }
}

/// A fake senko_image for tests and `-slidesAskFake`: a solid ember PNG after `delay`; `failure` throws instead.
struct ScriptedSlidesImageGenerator: SlidesImageGenerator, @unchecked Sendable {
    var delay: Duration = .milliseconds(30)
    var failure: String?
    var requests: SlidesAskImageRequests?

    @MainActor
    func generate(prompt: String, size: String, quality: String) async throws -> Data {
        requests?.append(prompt, size, quality)
        try await Task.sleep(for: delay)
        if let failure { throw DeckSession.Failure(message: failure) }
        return Self.png(width: 96, height: 64)
    }

    /// The UI tests' and screenshots' picture.
    static let uiTest = ScriptedSlidesImageGenerator(delay: .milliseconds(400))

    /// A solid ember PNG at one pixel per point.
    static func png(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { context in
            // style: exception (Document and canvas content: the scripted picture placed on the slide, a fixed ember fill)
            UIColor(red: 0xAF / 255, green: 0x45 / 255, blue: 0x1F / 255, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }
}
#endif
