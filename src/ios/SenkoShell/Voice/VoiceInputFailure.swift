import Foundation

/// Why a dictation produced nothing. `logTag` is the only part that reaches Release logs.
enum VoiceInputFailure: Equatable, Sendable {
    case tooShort(seconds: Double)
    case noSpeechRecognized
    case droppedWhileEditing
    case micPermissionDenied
    case speechPermissionDenied
    case noUsableProvider
    case transcribeFailed(String)
    case startFailed(String)

    var message: String {
        switch self {
        case .tooShort: AppLocalized("Keep talking a little longer")
        case .noSpeechRecognized: AppLocalized("No words came through. Try again.")
        case .droppedWhileEditing: AppLocalized("Finish editing, then dictate again")
        case .micPermissionDenied: AppLocalized("Turn on the microphone in Settings")
        case .speechPermissionDenied: AppLocalized("Turn on speech recognition in Settings")
        case .noUsableProvider: AppLocalized("Check your voice settings")
        case .transcribeFailed(let detail), .startFailed(let detail): detail
        }
    }

    var systemImage: String {
        switch self {
        case .tooShort, .noSpeechRecognized: "waveform.slash"
        case .droppedWhileEditing: "pencil.slash"
        case .micPermissionDenied, .speechPermissionDenied: "mic.slash.fill"
        case .noUsableProvider, .transcribeFailed, .startFailed: "exclamationmark.triangle.fill"
        }
    }

    var logTag: String {
        switch self {
        case .tooShort: "tooShort"
        case .noSpeechRecognized: "noSpeechRecognized"
        case .droppedWhileEditing: "droppedWhileEditing"
        case .micPermissionDenied: "micPermissionDenied"
        case .speechPermissionDenied: "speechPermissionDenied"
        case .noUsableProvider: "noUsableProvider"
        case .transcribeFailed: "transcribeFailed"
        case .startFailed: "startFailed"
        }
    }
}
