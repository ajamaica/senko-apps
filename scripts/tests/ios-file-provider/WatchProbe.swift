import Foundation
@main struct Probe {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        for folder in ["memory", "skills", "shared"] { try fm.createDirectory(at: AIChatViewModel.senkoAppGroupRoot.appendingPathComponent(folder), withIntermediateDirectories: true) }
        var nested = AIChatViewModel.senkoSharedPersistentDir
        for depth in 1...8 {
            nested.appendPathComponent("d\(depth)")
            try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        }
        AppGroupChangeWatcher.shared.start()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        var rows: [String: [String]] = ["start": Events.shared.take()]
        let file = AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("example.txt")
        try Data("fixture".utf8).write(to: file)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        rows["create"] = Events.shared.take()
        try Data("changed".utf8).write(to: file)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        rows["modify"] = Events.shared.take()
        try Data("atomic replacement".utf8).write(to: file, options: .atomic)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        rows["atomic-modify"] = Events.shared.take()
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        rows["foreground"] = Events.shared.take()
        try fm.removeItem(at: file)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        rows["delete"] = Events.shared.take()
        for depth in 1...8 {
            let relative = (1...depth).map { "d\($0)" }.joined(separator: "/")
            try Data("nested fixture".utf8).write(to: AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent(relative + "/new.txt"))
            try await Task.sleep(nanoseconds: 1_000_000_000)
            rows["depth-\(depth)"] = Events.shared.take()
        }
        AppGroupChangeWatcher.shared.start()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        rows["repeat-start"] = Events.shared.take()
        try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys, .prettyPrinted]).write(to: Fixture.root.appendingPathComponent("observations.json"))
    }
}
