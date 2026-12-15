import Foundation
import SenkoModelOptions

/// Native JSON casts and transport; option policy lives in Rust.
struct ModelUseOptions {
    struct Extras {
        let body: [String: Any]
        let headers: [String: String]
        let path: String?
        let warnings: [String]
        init(_ object: [String: Any]) {
            body = object["body"] as? [String: Any] ?? [:]
            headers = object["headers"] as? [String: String] ?? [:]
            path = object["path"] as? String
            warnings = object["warnings"] as? [String] ?? []
        }
    }
    struct Passthrough {
        let active: Bool
        let endpoint: String?
        let method: String
        let headers: [String: String]
        let body: [String: Any]
        let bodyMode: String
        let warnings: [String]
        init(_ object: [String: Any]) {
            active = object["active"] as? Bool ?? false
            endpoint = object["endpoint"] as? String
            method = object["method"] as? String ?? "POST"
            headers = object["headers"] as? [String: String] ?? [:]
            body = object["body"] as? [String: Any] ?? [:]
            bodyMode = object["bodyMode"] as? String ?? "merge"
            warnings = object["warnings"] as? [String] ?? []
        }
    }
    struct ImageConfig {
        let prompt: String?
        let n: Int
        let size: String?
        let quality: String?
        let endpointOverride: String?
        init(_ object: [String: Any]) {
            prompt = object["prompt"] as? String
            n = object["n"] as? Int ?? 1
            size = object["size"] as? String
            quality = object["quality"] as? String
            endpointOverride = object["endpointOverride"] as? String
        }
    }
    let snapshot: [String: Any]
    var passthrough: Passthrough { Passthrough(object("passthrough")) }
    var chat: Extras { Extras(object("chat")) }
    var image: Extras { Extras(object("image")) }
    var imageConfig: ImageConfig { ImageConfig(object("imageConfig")) }
    var generationConfig: [String: Any]? { snapshot["generationConfig"] as? [String: Any] }
    var customEndpoint: String? { snapshot["customEndpoint"] as? String }
    private func object(_ key: String) -> [String: Any] { snapshot[key] as? [String: Any] ?? [:] }
    enum Failure: Error { case transport }

    init(_ input: String) throws {
        let parsed = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any] ?? [:]
        func facts(_ object: [String: Any]) -> [String: Any] {
            var result: [String: Any] = [:]
            for key in ["prompt", "n", "number_of_images", "size", "image_size", "quality", "image_endpoint", "endpoint", "endpoint_path"] {
                guard let value = object[key] else { continue }
                var cast: [String: Any] = [:]
                if let text = value as? String {
                    cast["text"] = text
                    cast["trimmed"] = text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let integer = value as? Int { cast["integer"] = integer }
                result[key] = cast
            }
            return result
        }
        let packet = try JSONSerialization.data(withJSONObject: ["input": parsed, "facts": [
            "root": facts(parsed), "generation": facts(parsed["generation_config"] as? [String: Any] ?? [:]),
            "passthrough": facts(parsed["passthrough"] as? [String: Any] ?? [:])
        ]])
        let reply = packet.withUnsafeBytes { mo_resolve(1, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        defer { mo_release(reply.data, reply.len) }
        guard reply.status == 0, let bytes = reply.data,
              let decoded = try JSONSerialization.jsonObject(with: Data(bytes: bytes, count: reply.len)) as? [String: Any]
        else { throw Failure.transport }
        snapshot = decoded
    }
}
