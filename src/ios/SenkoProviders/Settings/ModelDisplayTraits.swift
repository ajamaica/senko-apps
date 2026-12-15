import SwiftUI

struct ModelDisplayTraits {
    let isOffline: Bool
    let requiresCredential: Bool
    let subtitle: String?
    let iconSymbol: String
    let tint: Color
}
extension ModelEntry {
    var displayTraits: ModelDisplayTraits {
        let flags = model.modalityOverride ?? model.capabilities.supportedModalities
        let speechOutput = flags.contains(.audioOutput)
        let speechInput = flags.contains(.audioInput)
        if providerInstanceId.hasPrefix("__builtin_system_speech__") {
            let online = id.hasSuffix("/system-asr-online")
            return .init(isOffline: !online, requiresCredential: false,
                subtitle: online ? AppLocalized("iOS built-in, needs network") : AppLocalized("iOS built-in, works offline"),
                iconSymbol: speechOutput ? "speaker.wave.2" : speechInput ? "mic" : "cpu", tint: .blue)
        }
        let icon = speechOutput ? "speaker.wave.2" : speechInput ? "mic" : flags.contains(.imageOutput) ? "photo" : "circle.fill"
        return .init(isOffline: false, requiresCredential: true, subtitle: nil, iconSymbol: icon, tint: Self.providerTint(model.provider))
    }
    static func providerTint(_ provider: String) -> Color {
        switch provider.lowercased() {
        case "anthropic": .purple
        case "google", "google gemini": .blue
        case "openai": .green
        case "antigravity": .orange
        case "openrouter": .cyan
        default: .gray
        }
    }
}
