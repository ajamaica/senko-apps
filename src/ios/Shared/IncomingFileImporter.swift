import Foundation

enum ExternalFileImporter {
    static func canIngest(_ url: URL) -> Bool { url.isFileURL }

    static func ingest(_ url: URL, into coordinator: ShareCoordinator) -> Bool {
        guard canIngest(url), let directory = SharedContainerStore.sharedFileDirectory else { return false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let suffix = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
        let name = "open-" + UUID().uuidString + suffix
        let target = directory.appendingPathComponent(name)
        var staged = false
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { source in
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: source, to: target)
                staged = true
            } catch {
                AppLogger(category: "IncomingFileImporter").error("Could not stage incoming file: \(error.localizedDescription)")
            }
        }
        guard staged, coordinationError == nil,
              SharedContainerStore.commitPendingShare([.init(kind: .attachment, value: name)]) else {
            try? FileManager.default.removeItem(at: target)
            return false
        }
        Task { @MainActor in coordinator.raisePendingShare() }
        return true
    }
}
