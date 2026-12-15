import Foundation

enum ThinkingLevelCatalog {
    static func declaredMaxLevel(for modelId: String) -> ThinkingLevel? {
        let id = modelId.lowercased()
        if ["gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna"].contains(where: id.hasPrefix) { return .max }
        if id.hasPrefix("gpt-5.5") { return .xhigh }
        if ["mimo", "agnes", "seed-", "bytedance-seed"].contains(where: id.contains) { return .high }
        if id.replacingOccurrences(of: ".", with: "-").hasPrefix("claude-opus-4") { return .max }
        return nil
    }
}
