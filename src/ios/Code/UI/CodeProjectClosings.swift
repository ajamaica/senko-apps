import Foundation

/// Workspace closes in flight, per project. `CodeWorkspaceModel.close` registers before its first suspension and `load`
/// waits for none of the same project, so a new workspace never opens a project an old one is still saving and closing.
@MainActor
enum CodeProjectClosings {
    private static var running: [CodeProjectID: Int] = [:]
    private static var waiting: [CodeProjectID: [CheckedContinuation<Void, Never>]] = [:]

    static func begin(_ id: CodeProjectID) { running[id, default: 0] += 1 }

    static func end(_ id: CodeProjectID) {
        let left = (running[id] ?? 1) - 1
        guard left <= 0 else { running[id] = left; return }
        running[id] = nil
        for waiter in waiting.removeValue(forKey: id) ?? [] { waiter.resume() }
    }

    static func wait(_ id: CodeProjectID) async {
        while (running[id] ?? 0) > 0 {
            await withCheckedContinuation { waiting[id, default: []].append($0) }
        }
    }
}

/// Projects with a live workspace, in any window. One project has one workspace at a time: a second open (another
/// iPad window) is refused with `CodeFailure.openElsewhere`, because the engine gives both the same buffers and one
/// window's close would drop the other's edits. `CodeProjectOpener` claims a project for as long as it holds it.
@MainActor
enum CodeLiveWorkspaces {
    private static var live: Set<CodeProjectID> = []

    /// True when `id` had no live workspace and now has this one.
    static func claim(_ id: CodeProjectID) -> Bool { live.insert(id).inserted }

    static func release(_ id: CodeProjectID) { live.remove(id) }

    static func isLive(_ id: CodeProjectID) -> Bool { live.contains(id) }
}
