import Foundation
@main struct Probe {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let root = AIChatViewModel.senkoSharedPersistentDir
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        AppGroupChangeWatcher.shared.start()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        var rows: [String: [String]] = ["start": Events.shared.take()]
        func capture(_ key: String) async throws {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            rows[key] = Events.shared.take()
        }
        let folder = root.appendingPathComponent("new/deep")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try await capture("new-tree")
        try Data("one".utf8).write(to: folder.appendingPathComponent("one.txt"))
        try await capture("new-tree-file")
        try fm.moveItem(at: root.appendingPathComponent("new"), to: root.appendingPathComponent("renamed"))
        try await capture("rename-tree")
        try Data("two".utf8).write(to: root.appendingPathComponent("renamed/deep/two.txt"))
        try await capture("renamed-tree-file")
        try fm.removeItem(at: root.appendingPathComponent("renamed"))
        try await capture("delete-tree")
        try fm.createDirectory(at: root.appendingPathComponent("renamed/deep"), withIntermediateDirectories: true)
        try await capture("recreate-tree")
        try Data("three".utf8).write(to: root.appendingPathComponent("renamed/deep/three.txt"))
        try await capture("recreated-tree-file")
        try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys, .prettyPrinted]).write(to: Fixture.root.appendingPathComponent("observations.json"))
    }
}
