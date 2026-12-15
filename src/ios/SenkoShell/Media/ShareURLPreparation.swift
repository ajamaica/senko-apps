import Foundation
import UniformTypeIdentifiers

enum ShareURLPreparation {
    static func prepare(_ source: URL, temporaryDirectory: URL = FileManager.default.temporaryDirectory) -> URL? {
        guard source.isFileURL, !isRegisteredExtension(source.pathExtension) else { return nil }
        let files = FileManager.default
        guard files.fileExists(atPath: source.path) else { return nil }
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let cleaned = String(source.deletingPathExtension().lastPathComponent.filter { allowed.contains($0) }.prefix(40))
        let name = cleaned.isEmpty ? "share" : cleaned
        // Each request owns its directory, even when equal basenames arrive in the same millisecond.
        let directory = temporaryDirectory.appendingPathComponent("SenkoSharedFiles", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let destination = directory.appendingPathComponent("\(name)-\(Int64(Date().timeIntervalSince1970 * 1000)).bin")
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try files.copyItem(at: source, to: destination)
            return destination
        } catch {
            try? files.removeItem(at: directory)
            return nil
        }
    }

    private static func isRegisteredExtension(_ value: String) -> Bool {
        let scalars = value.unicodeScalars
        guard (1...8).contains(scalars.count), scalars.allSatisfy({
            (48...57).contains($0.value) || (65...90).contains($0.value) || (97...122).contains($0.value)
        }), let type = UTType(filenameExtension: value) else { return false }
        return !type.isDynamic
    }
}
