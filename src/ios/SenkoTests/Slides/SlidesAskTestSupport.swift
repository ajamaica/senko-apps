import XCTest
@testable import Senko

/// Counts calls across tasks (a hook that fires once).
final class AskTestCounter: @unchecked Sendable {
    private var value = 0
    func next() -> Int { defer { value += 1 }; return value }
}

/// Waits (up to `timeout` seconds) until `condition` holds.
@MainActor
func slidesAskWait(_ timeout: TimeInterval = 20, _ condition: () -> Bool) async throws {
    let end = Date().addingTimeInterval(timeout)
    while !condition() {
        guard Date() < end else { XCTFail("timed out waiting"); return }
        try await Task.sleep(for: .milliseconds(30))
    }
}

/// The deck's newest undo step's label (`document.inspect`'s `undo`).
@MainActor
func slidesAskUndoLabel(_ model: DeckModel) async throws -> DeckValue {
    try await model.worker.query("document.inspect", projectID: model.snapshot?.projectID)["undo"]
}

/// The current slide's object texts.
@MainActor
func slidesAskTexts(_ model: DeckModel) -> [String] {
    model.state["slide"]["shapes"].array.map { $0["text"].text }.filter { !$0.isEmpty }
}

/// Opens once; waiting is not cancellation-aware, like a picture request that finishes whatever Stop did
/// (SlidesAskImageTests).
@MainActor
final class SlidesAskGate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var isOpen = false

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

/// A picture that comes only when the gate opens; it records what it was asked for.
struct GatedImages: SlidesImageGenerator, @unchecked Sendable {
    let gate: SlidesAskGate
    let requests: SlidesAskImageRequests

    @MainActor
    init(gate: SlidesAskGate) {
        self.gate = gate
        requests = SlidesAskImageRequests()
    }

    @MainActor
    func generate(prompt: String, size: String, quality: String) async throws -> Data {
        requests.append(prompt, size, quality)
        await gate.wait()
        return ScriptedSlidesImageGenerator.png(width: 8, height: 8)
    }
}

/// A picture of exactly these bytes, at once; it records what it was asked for (SlidesAskImageTests).
struct FixedImages: SlidesImageGenerator, @unchecked Sendable {
    let bytes: Data
    let requests: SlidesAskImageRequests

    @MainActor
    init(_ bytes: Data) {
        self.bytes = bytes
        requests = SlidesAskImageRequests()
    }

    @MainActor
    func generate(prompt: String, size: String, quality: String) async throws -> Data {
        requests.append(prompt, size, quality)
        return bytes
    }
}

/// The managed generator with a made-up Senko account image entry and `request` in place of the network.
@MainActor
func slidesAskManagedImages(_ request: @escaping @MainActor @Sendable (LLMModel, String, String, String) async throws -> LLMResponse)
    -> ManagedSlidesImageGenerator {
    let model = LLMModel(id: "senko-image", displayName: "Senko Images", provider: "openai", modalityOverride: [.textInput, .imageOutput])
    let entry = ModelEntry(providerInstanceId: SenkoManaged.instanceID, model: model)
    return ManagedSlidesImageGenerator(entry: { entry }, request: request)
}
