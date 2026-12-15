import Foundation
@main struct Probe {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        AppGroupChangeWatcher.shared.start()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        var rows: [String: Any] = ["start": Events.shared.take(), "providerRootCreated": fm.fileExists(atPath: AIChatViewModel.senkoAppGroupRoot.path)]
        try fm.createDirectory(at: AIChatViewModel.senkoSharedPersistentDir, withIntermediateDirectories: true)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        rows["root-created"] = Events.shared.take()
        AppGroupChangeWatcher.shared.start()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        rows["restart"] = Events.shared.take()
        try Data("fixture".utf8).write(to: AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("after.txt"))
        try await Task.sleep(nanoseconds: 1_000_000_000)
        rows["file-created"] = Events.shared.take()
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        rows["foreground"] = Events.shared.take()
        try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys, .prettyPrinted]).write(to: Fixture.root.appendingPathComponent("observations.json"))
    }
}
