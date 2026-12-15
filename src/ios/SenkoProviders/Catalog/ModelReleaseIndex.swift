import Foundation

struct ModelReleaseIndex: Sendable {
    struct Rank {
        let releaseDay: Int?
        let outputCostPerMTok: Double
        let contextWindow: Int
        let displayName: String
    }

    private let index: ModelsDevAPI.ReleaseIndex?
    init(index: ModelsDevAPI.ReleaseIndex?) { self.index = index }

    func rank(modelId: String, displayName: String, contextWindow: Int?) -> Rank {
        let release = lookup(modelId)
        return Rank(releaseDay: release?.day, outputCostPerMTok: release?.outputCost ?? 0,
                    contextWindow: contextWindow ?? release?.context ?? 0, displayName: displayName)
    }

    private func lookup(_ modelId: String) -> ModelsDevAPI.ReleaseEntry? {
        guard let index else { return nil }
        var id = modelId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let stop = id.firstIndex(where: { $0 == ":" || $0 == "@" }) { id = String(id[..<stop]) }
        for prefix in ["us.", "eu.", "apac.", "global."] where id.hasPrefix(prefix) {
            id.removeFirst(prefix.count); break
        }
        if let exact = index.byFullId[id] { return exact }
        var tail = id.split(separator: "/").last.map(String.init) ?? id
        if let dot = tail.firstIndex(of: "."), dot != tail.startIndex,
           tail[..<dot].allSatisfy(\.isLetter) { tail = String(tail[tail.index(after: dot)...]) }
        if let exact = index.byTail[tail] { return exact }
        if tail.count > 9, tail.suffix(9).hasPrefix("-20"), tail.suffix(8).allSatisfy(\.isNumber) {
            tail.removeLast(9)
            if let dated = index.byTail[tail] { return dated }
        }
        var segments = tail.split(separator: "-")
        while segments.count > 1 {
            segments.removeLast()
            if let family = index.byTail[segments.joined(separator: "-")] { return family }
        }
        return nil
    }

    static func sorted(_ entries: [ModelEntry], loadIndex: () -> ModelsDevAPI.ReleaseIndex? = ModelsDevAPI.releaseIndex) -> [ModelEntry] {
        guard entries.count > 1 else { return entries }
        let resolver = Self(index: loadIndex())
        let ranks = entries.map { resolver.rank(modelId: $0.baseModel.id, displayName: $0.baseModel.displayName, contextWindow: $0.baseModel.contextWindow) }
        return entries.indices.sorted { left, right in
            let a = ranks[left], b = ranks[right]
            if a.releaseDay != b.releaseDay { return (a.releaseDay ?? Int.min) > (b.releaseDay ?? Int.min) }
            if a.outputCostPerMTok != b.outputCostPerMTok { return a.outputCostPerMTok > b.outputCostPerMTok }
            if a.contextWindow != b.contextWindow { return a.contextWindow > b.contextWindow }
            let names = a.displayName.localizedCaseInsensitiveCompare(b.displayName)
            if names != .orderedSame { return names == .orderedAscending }
            if entries[left].baseModel.id != entries[right].baseModel.id { return entries[left].baseModel.id < entries[right].baseModel.id }
            return left < right
        }.map { entries[$0] }
    }

    static func parseReleaseDate(_ raw: String) -> (date: Date, day: Int)? {
        let parts = raw.split(separator: "-", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), parts[0].count == 4,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let year = Int(parts[0]), let month = Int(parts[1]), (1...12).contains(month),
              let day = parts.count == 3 ? Int(parts[2]) : 1, (1...31).contains(day) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        return (date, Int(date.timeIntervalSince1970 / 86400))
    }
}
