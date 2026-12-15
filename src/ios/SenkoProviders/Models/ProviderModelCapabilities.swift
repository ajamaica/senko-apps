import Foundation

struct ModelModality: OptionSet, Codable, Hashable, Sendable {
    let rawValue: Int
    init(rawValue: Int) { self.rawValue = rawValue }

    static let textInput = Self(rawValue: 1)
    static let textOutput = Self(rawValue: 2)
    static let imageInput = Self(rawValue: 4)
    static let pdfInput = Self(rawValue: 8)
    static let audioInput = Self(rawValue: 16)
    static let videoInput = Self(rawValue: 32)
    static let imageOutput = Self(rawValue: 64)
    static let audioOutput = Self(rawValue: 128)
    static let videoOutput = Self(rawValue: 256)
    static let allInputs: Self = [.textInput, .imageInput, .pdfInput, .audioInput, .videoInput]
    static let allOutputs: Self = [.textOutput, .imageOutput, .audioOutput, .videoOutput]
    static let textOnly: Self = [.textInput, .textOutput]
    static let vision: Self = [.textInput, .textOutput, .imageInput, .pdfInput]
    static let fullMultimodalInput: Self = [.textInput, .textOutput, .imageInput, .pdfInput, .audioInput, .videoInput]
    static let fullMultimodal = fullMultimodalInput
    var inputs: Self { intersection(.allInputs) }
    var outputs: Self { intersection(.allOutputs) }

    init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(Int.self)
    }
    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(rawValue)
    }
}

enum ProviderAuthMethod: String, Codable, Hashable, Sendable { case apiKey, oauth }

struct ModelCapabilities: Codable, Hashable, Sendable {
    let supportedModalities: ModelModality
    let supportedAuth: Set<ProviderAuthMethod>
}

enum ThinkingLevel: String, Codable, CaseIterable, Comparable, Sendable {
    case off, low, medium, high, xhigh, max, ultra
    static func decoded(_ raw: String) -> Self { Self(rawValue: raw) ?? .xhigh }
    static func < (lhs: Self, rhs: Self) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
    var isEnabled: Bool { self != .off }
    var displayName: String {
        switch self {
        case .off: AppLocalized("Off")
        case .low: AppLocalized("Low")
        case .medium: AppLocalized("Med")
        case .high: AppLocalized("High")
        case .xhigh: AppLocalized("XHigh")
        case .max: AppLocalized("Max")
        case .ultra: AppLocalized("Ultra")
        }
    }
}
