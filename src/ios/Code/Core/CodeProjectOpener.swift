import Foundation

/// The workspace the library's cover shows, owned by the library: the cover's dismissal closes it (`close`), and so does
/// the library going away with the cover still up (App Lock, Production closed: this is released and closes in
/// `deinit`). The workspace view never closes the project itself on disappearing, so presenting the Terminal over it
/// can't. `CodeWorkspaceModel.close` is idempotent.
@MainActor final class CodeOpenWorkspace: Identifiable {
    let model: CodeWorkspaceModel
    var id: CodeProjectID { model.project.id }

    init(model: CodeWorkspaceModel) { self.model = model }

    func close() async { await model.close() }

    deinit {
        let model = model
        Task { @MainActor in await model.close() }
    }
}

/// The library's one open project: `open` takes the coordinator's hold for a single project at a time (a second call
/// while one is opening or open does nothing and returns false), and `close` releases exactly that hold. When the
/// library goes away mid-open (`viewDisappeared`: Production closed, App Lock, the cover torn down), an open that
/// returns afterwards gives its hold straight back. A workspace already showing keeps its hold; its cover's dismissal
/// releases it. While it holds a project it also claims it (`CodeLiveWorkspaces`): another window's opener is refused
/// with `.openElsewhere`.
@MainActor final class CodeProjectOpener {
    private let take: @MainActor (CodeProjectID) async throws -> Void
    private let give: @MainActor (CodeProjectID) async throws -> Void
    /// The project being opened (between the call and the coordinator's answer).
    private(set) var pending: CodeProjectID?
    /// The project whose hold this opener took.
    private(set) var held: CodeProjectID?
    /// The view went away while `pending` was opening: that open releases its hold when it returns.
    private var abandoned = false

    convenience init(coordinator: CodeCoordinator) {
        self.init(open: { _ = try await coordinator.open($0) }, close: { try await coordinator.close($0) })
    }

    /// `open` takes one hold on the project, `close` gives one back (tests wrap the coordinator's).
    init(open: @escaping @MainActor (CodeProjectID) async throws -> Void,
         close: @escaping @MainActor (CodeProjectID) async throws -> Void) {
        take = open
        give = close
    }

    /// Takes the hold on `id`; false when another open is in flight, a project is already held, or the library went
    /// away before the open returned (its hold is then given back at once).
    func open(_ id: CodeProjectID) async throws -> Bool {
        guard pending == nil, held == nil else { return false }
        guard CodeLiveWorkspaces.claim(id) else { throw CodeFailure.openElsewhere }
        pending = id
        abandoned = false
        defer { pending = nil; abandoned = false }
        do { try await take(id) } catch {
            CodeLiveWorkspaces.release(id)
            throw error
        }
        if abandoned {
            try? await give(id)
            CodeLiveWorkspaces.release(id)
            return false
        }
        held = id
        return true
    }

    /// The library left the screen: an open still in flight gives its hold back when it returns.
    func viewDisappeared() {
        if pending != nil { abandoned = true }
    }

    /// Releases the hold `open` took, if any.
    func close() async {
        guard let id = held else { return }
        held = nil
        try? await give(id)
        CodeLiveWorkspaces.release(id)
    }

    /// The library went away still holding a project (its cover torn down without `onDismiss`): the hold goes back.
    deinit {
        guard let id = held else { return }
        let give = give
        Task { @MainActor in
            try? await give(id)
            CodeLiveWorkspaces.release(id)
        }
    }
}
