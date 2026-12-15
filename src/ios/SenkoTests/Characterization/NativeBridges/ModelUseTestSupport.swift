import Foundation
import UIKit
@testable import Senko

/// Maps `/var/senko/<rest>` to `<root>/<rest>`, like an invocation that grants
/// the whole guest tree. `refused` guest prefixes map to nothing.
final class FakeModelUseFiles: ModelUseFileAccess, @unchecked Sendable {
    let root: String
    let refused: [String]
    let isCancelled: Bool

    init(refused: [String] = [], cancelled: Bool = false) {
        let directory = (NSTemporaryDirectory() as NSString).appendingPathComponent("modeluse-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        root = directory
        self.refused = refused
        isCancelled = cancelled
    }

    func hostPath(_ guest: String, writing: Bool) -> String? {
        guard guest.hasPrefix("/var/senko/"), !refused.contains(where: { guest.hasPrefix($0) }) else { return nil }
        return root + "/" + guest.dropFirst("/var/senko/".count)
    }

    func guestPath(_ host: String) -> String? {
        guard host.hasPrefix(root + "/") else { return nil }
        return "/var/senko/" + host.dropFirst(root.count + 1)
    }

    /// Writes `data` at a guest path and returns the host path.
    @discardableResult
    func put(_ guest: String, _ data: Data) -> String {
        let host = hostPath(guest, writing: true)!
        try? FileManager.default.createDirectory(atPath: (host as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: host, contents: data)
        return host
    }

    func remove() { try? FileManager.default.removeItem(atPath: root) }
}

enum ModelUseFixtures {
    static func instance(_ id: String, label: String, type: ProviderType = .openAI, enabled: Bool = true,
                         mode: ImageEndpointMode = .auto, resolved: ImageEndpointMode? = nil) -> ProviderInstance {
        ProviderInstance(id: id, label: label, providerType: type, credentialType: .apiKey, isEnabled: enabled,
                         imageEndpointMode: mode, imageEndpointResolved: resolved)
    }

    static func candidate(_ id: String, name: String, provider: String = "OpenAI", on instance: ProviderInstance?,
                          instanceID: String? = nil, modalities: ModelModality? = nil) -> ModelUseCandidate {
        let model = LLMModel(id: id, displayName: name, provider: provider, modalityOverride: modalities)
        let entry = ModelEntry(providerInstanceId: instanceID ?? instance?.id ?? "missing", model: model)
        return ModelUseCandidate(entry: entry, instance: instance)
    }

    /// A, B, C enabled; D disabled (spec §14.8 order).
    static var resolutionCandidates: [ModelUseCandidate] {
        let openAI = instance("openai-1", label: "OpenAI")
        let deepseek = instance("deepseek-1", label: "deepseek")
        let other = instance("other-1", label: "Other", enabled: false)
        return [
            candidate("gpt-4o", name: "GPT-4o", on: openAI),
            candidate("gpt-4o-mini", name: "GPT-4o mini", on: openAI),
            candidate("deepseek-ai/DeepSeek-V4", name: "DeepSeek V4", provider: "DeepSeek", on: deepseek),
            candidate("gpt-4o", name: "GPT-4o", on: other),
        ]
    }

    static func pngData() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
    }

    static func date(_ iso: String = "2026-11-04T10:00:00Z") -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    static func writer(_ files: FakeModelUseFiles?, session: String? = nil, model: String = "m",
                       output: String? = nil, timestamp: Int = 1_730_000_000) -> ModelUseFileWriter {
        ModelUseFileWriter(context: ModelUseContext(files: files, sessionID: session), modelID: model,
                           outputHostPath: output.flatMap { files?.hostPath($0, writing: true) },
                           runTimestamp: timestamp, now: date())
    }

    static func request(input: String = #"{"messages":[{"role":"user","content":"hi"}]}"#, system: String? = "S",
                        isDefault: Bool = false, output: String? = nil, streamFd: Int32 = -1) -> ModelUseRunRequest {
        ModelUseRunRequest(idOrName: "m", providerFilter: nil, inputJSON: input, systemPrompt: system,
                           systemPromptIsDefault: isDefault, maxTokens: 100, temperature: -1,
                           outputHostPath: output, streamFd: streamFd)
    }

    static func sortedJSON(_ object: Any) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }
}
