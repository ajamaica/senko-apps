import Foundation
import XCTest
@testable import Senko

/// A clock that moves only when a test says so (the approval timeout).
final class ManualClock: Clock, @unchecked Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration
        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (a: Instant, b: Instant) -> Bool { a.offset < b.offset }
    }

    private let lock = NSLock()
    private var current = Instant(offset: .zero)
    private var sleepers: [(id: UUID, deadline: Instant, continuation: CheckedContinuation<Void, Error>)] = []

    var now: Instant { lock.withLock { current } }
    var minimumResolution: Duration { .zero }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if deadline <= current { lock.unlock(); continuation.resume(); return }
                sleepers.append((id, deadline, continuation))
                lock.unlock()
            }
        } onCancel: {
            lock.lock()
            let cancelled = sleepers.filter { $0.id == id }
            sleepers.removeAll { $0.id == id }
            lock.unlock()
            cancelled.forEach { $0.continuation.resume(throwing: CancellationError()) }
        }
    }

    func advance(by duration: Duration) {
        lock.lock()
        current = current.advanced(by: duration)
        let due = sleepers.filter { $0.deadline <= current }
        sleepers.removeAll { $0.deadline <= current }
        lock.unlock()
        due.forEach { $0.continuation.resume() }
    }
}

/// Code projects on a real engine for the Senko tool tests: a store (in the app's real shared library when the guest
/// shell must see the project, else a temp folder), its coordinator, projects and their workspaces, all cleaned up.
@MainActor
final class CodeSenkoFixture {
    let base: URL
    let store: CodeStore
    let coordinator: CodeCoordinator
    private(set) var models: [CodeWorkspaceModel] = []
    private var projectFolders: [URL] = []

    /// `guestVisible`: projects go in `SenkoPaths.shared/Code`, which the runtime mounts at /var/senko/shared/Code.
    init(name: String, guestVisible: Bool) throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let library = guestVisible
            ? AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("Code", isDirectory: true)
            : base.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        store = CodeStore(library: library, appData: base.appendingPathComponent("AppData", isDirectory: true),
                          trash: base.appendingPathComponent("Trash", isDirectory: true))
        coordinator = CodeCoordinator(store: store)
    }

    /// A library project holding `files` (relative path: text), named uniquely.
    func project(_ prefix: String = "Proj", _ files: [String: String] = [:]) async throws -> CodeRecent {
        let name = "\(prefix)-\(UUID().uuidString.prefix(8))"
        let recent = try await coordinator.create(name: name)
        let root = store.library.appendingPathComponent(name, isDirectory: true)
        projectFolders.append(root)
        for (rel, text) in files {
            let url = root.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return recent
    }

    func root(_ recent: CodeRecent) -> URL {
        guard case .library(let name) = recent.location else { return base }
        return store.library.appendingPathComponent(name, isDirectory: true)
    }

    func text(_ recent: CodeRecent, _ rel: String) -> String? {
        try? String(contentsOf: root(recent).appendingPathComponent(rel), encoding: .utf8)
    }

    /// The project's workspace, loaded, with its chat on `loadVM` (the harness's view model, or a fresh one).
    func workspace(_ recent: CodeRecent, loadVM: ((DocumentRef) async -> AIChatViewModel)? = nil,
                   open paths: [String] = []) async throws -> (CodeWorkspaceModel, CodeEditorHost) {
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator, autosaveDelay: .seconds(60))
        models.append(model)
        model.senkoLoadVM = loadVM ?? { _ in AIChatViewModel() }
        await model.load()
        for path in paths { await model.open(path) }
        let host = try XCTUnwrap(model.senko)
        await model.senkoOpening?.value
        return (model, host)
    }

    func tearDown() async {
        for model in models { await model.close(answered: true) }
        models = []
        await coordinator.closeAll()
        for folder in projectFolders { try? FileManager.default.removeItem(at: folder) }
        try? FileManager.default.removeItem(at: base)
    }
}

/// Tool-call JSON for `host.handle`.
func codeArgs(_ values: [String: Any]) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: values.merging(["tool_title": "t"]) { a, _ in a })) ?? Data("{}".utf8)
    return String(data: data, encoding: .utf8) ?? "{}"
}
