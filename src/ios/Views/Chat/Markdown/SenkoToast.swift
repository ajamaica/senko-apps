import Foundation

/// Forwards to `SenkoPassingNote`, which replaces it (Senko Style 1.0). Kept until its last caller moves.
enum SenkoToast {
    static func show(_ message: String, duration: TimeInterval = 1.6,
                     systemImage: String = "checkmark.circle.fill") {
        SenkoPassingNote.show(message, systemImage: systemImage, duration: .milliseconds(Int(duration * 1000)))
    }
}
