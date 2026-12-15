import Foundation

/// A small shared-container trace for failures across the app/extension boundary.
enum FPSyncTraceLog {
    private static let writer = DispatchQueue(label: "com.usesenko.provider.trace")

    static func log(_ message: String) {
        writer.async {
            guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.usesenko.app") else { return }
            let directory = group.appendingPathComponent("SenkoConfig", isDirectory: true)
            let file = directory.appendingPathComponent("fp-sync-trace.log")
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
            let line = Data("[\(format.string(from: Date()))] [FPSyncTrace] \(message)\n".utf8)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: file.path) {
                    let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
                    if size > 256 * 1024 {
                        let old = try Data(contentsOf: file)
                        try Data(old.suffix(128 * 1024)).write(to: file, options: .atomic)
                    }
                    let handle = try FileHandle(forWritingTo: file)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: line)
                } else {
                    try line.write(to: file, options: .atomic)
                }
            } catch {
                // Trace failures must not interrupt File Provider operations.
            }
        }
    }
}
