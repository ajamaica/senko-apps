import SwiftUI

/// On wide windows the chat presents Senko Computer itself (docked beside the
/// transcript); tool views call this with the tapped step instead of opening
/// their own sheet. nil everywhere else.
private struct OpenSenkoComputerKey: EnvironmentKey {
    static let defaultValue: ((UUID) -> Void)? = nil
}

extension EnvironmentValues {
    var openSenkoComputer: ((UUID) -> Void)? {
        get { self[OpenSenkoComputerKey.self] }
        set { self[OpenSenkoComputerKey.self] = newValue }
    }
}

/// When a tool step started, as HH:mm:ss. One shared POSIX formatter, so
/// every locale shows the same digits and no capsule allocates its own.
enum SenkoStepTimestampFormatter {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    static func string(from date: Date) -> String {
        formatter.string(from: date)
    }
}

/// A finished file step shows the file itself, read through the session's
/// file system off the main thread (never from `body`): the first 64 KB, as
/// text, or nil when the file is empty, binary or unreadable.
struct RuntimeFileText<Content: View>: View {
    let path: String
    let sessionID: String?
    let content: (String?) -> Content
    @State private var text: String?

    static var readLimit: Int { 65536 }

    var body: some View {
        content(text).task(id: (sessionID ?? "") + ":" + path) {
            text = nil
            let read = try? await Task.detached(priority: .utility) {
                try SandboxKernel.shared.withFiles(sessionID: sessionID) { files -> String? in
                    let bytes = try files.read(path, maximum: Self.readLimit)
                    return Self.decode(bytes)
                }
            }.value
            if !Task.isCancelled { text = read ?? nil }
        }
    }

    static func decode<Bytes: Collection>(_ bytes: Bytes) -> String? where Bytes.Element == UInt8 {
        guard !bytes.isEmpty, !bytes.contains(0) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }
}
