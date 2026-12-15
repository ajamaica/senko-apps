import Foundation

enum VoiceLog {
    static func log(_ message: @autoclosure () -> String) {
        #if DEBUG
        AppLogger(category: "Voice").info(message())
        #endif
    }
}
