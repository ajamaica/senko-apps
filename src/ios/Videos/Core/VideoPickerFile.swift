import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// Keep the provider's file alive until the serial worker owns a project copy.
struct VideoPickerFile: Transferable, Sendable {
    let file: URL
    let directory: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            try receive(received.file, fallbackExtension: "mov")
        }
        FileRepresentation(importedContentType: .jpeg) { received in
            try receive(received.file, fallbackExtension: "jpg", replaceExtension: true)
        }
    }
    private static func receive(_ source: URL, fallbackExtension: String, replaceExtension: Bool = false) throws -> Self {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Videos-Picker-\(UUID().uuidString)", isDirectory: true) // l10n-ok: a file name
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = replaceExtension ? source.deletingPathExtension().lastPathComponent + "." + fallbackExtension : source.pathExtension.isEmpty ? source.lastPathComponent + "." + fallbackExtension : source.lastPathComponent
        let file = directory.appendingPathComponent(name)
        do { try FileManager.default.copyItem(at: source, to: file); return Self(file: file, directory: directory) }
        catch { try? FileManager.default.removeItem(at: directory); throw error }
    }
}
