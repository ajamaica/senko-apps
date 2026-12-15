import Foundation

enum SessionModelSource: Codable, Hashable, Sendable {
    case directEntry(modelEntryId: String, compositeKey: String? = nil)
    case group(groupId: String, resolvedEntryId: String)

    var preferredReference: String {
        switch self {
        case .directEntry(let id, let composite): composite ?? id
        case .group(_, let resolved): resolved
        }
    }
}

struct SessionModelBinding: Codable, Hashable, Sendable {
    let sessionId: String
    var primarySource: SessionModelSource
    var subModelSource: SessionModelSource?
    init(sessionId: String, primarySource: SessionModelSource, subModelSource: SessionModelSource? = nil) {
        self.sessionId = sessionId
        self.primarySource = primarySource
        self.subModelSource = subModelSource
    }
}

struct SessionInferenceConfig: Codable, Hashable, Sendable {
    var thinkingLevel: ThinkingLevel = .off
    var thinkingEnabled: Bool { thinkingLevel.isEnabled }
    init() {}

    private enum CodingKeys: String, CodingKey { case thinkingLevel, thinkingEnabled }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        if let raw = try fields.decodeIfPresent(String.self, forKey: .thinkingLevel) {
            thinkingLevel = .decoded(raw)
        } else {
            thinkingLevel = try fields.decodeIfPresent(Bool.self, forKey: .thinkingEnabled) == true ? .medium : .off
        }
    }
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(thinkingLevel, forKey: .thinkingLevel)
    }
}
