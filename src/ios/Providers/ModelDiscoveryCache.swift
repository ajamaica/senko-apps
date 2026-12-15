import Foundation
import CryptoKit

/// Credential-only identity and the original disk schema are shared by all live
/// discovery adapters. Empty entries are valid; failed reads/writes are best effort.
struct ModelDiscoveryCache {
    var load: (String) -> [LLMModel]?
    var save: ([LLMModel], String) -> Void

    private struct Entry: Codable {
        let models: [LLMModel]
        let date: Date
    }

    static func disk(directory: URL, now: @escaping () -> Date = Date.init) -> Self {
        func file(_ credential: String) -> URL {
            let digest = SHA256.hash(data: Data(credential.utf8))
            let key = digest.map { String(format: "%02x", $0) }.joined()
            return directory.appendingPathComponent(key + ".json")
        }
        return Self(load: { credential in
            guard let data = try? Data(contentsOf: file(credential)),
                  let entry = try? JSONDecoder().decode(Entry.self, from: data),
                  now().timeIntervalSince(entry.date) < 7 * 24 * 3600 else { return nil }
            return entry.models
        }, save: { models, credential in
            guard let data = try? JSONEncoder().encode(Entry(models: models, date: now())) else { return }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file(credential), options: .atomic)
        })
    }
}
