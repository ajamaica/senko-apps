import Foundation

/// Code in the chat list: a project's chat lists Code's stub tools while the project is closed, and a tap on its row
/// opens the project with Senko's panel open. Registered at app start only while `CodeFeature` is on. Android twin:
/// code/senko/CodeEditorDocuments.kt.
@MainActor
enum CodeEditorDocuments {
    static let kind = CodeEditorHost.kind

    /// Projects whose next workspace opens on Senko, over the tab it was left on (`takeStartTab`), with when the row
    /// asked: a request the library never acted on lapses after `startTabLifetime`, so a later open of its own keeps
    /// the saved tab.
    private static var startOnSenko: [CodeProjectID: ContinuousClock.Instant] = [:]
    static let startTabLifetime: Duration = .seconds(30)

    static func register() {
        guard CodeFeature.isEnabled else { return }
        EditorDocumentCatalog.register(kind: kind, stubTools: CodeAgentTools.stubDefinitions, ownsShell: true) { open($0) }
    }

    /// Shows the project `ref` names, with Senko's panel open. The project is found by its id in Code's recents, so a rename
    /// keeps working. False when there is no such project (the row then opens as a plain chat). A project whose
    /// workspace is open goes to Senko in place. `store` and `show` (tests) stand in for the app's store and for asking
    /// this window's Code presenter for the folder.
    static func open(_ ref: DocumentRef, store: CodeStore? = nil, show: ((URL) -> Void)? = nil) -> Bool {
        guard ref.kind == kind, let uuid = UUID(uuidString: ref.id) else { return false }
        let id = CodeProjectID(raw: uuid)
        if let workspace = CodeEditorHost.live(id)?.workspace {
            workspace.senkoOpen = true
            return true
        }
        let store = store ?? CodeStore.applicationStore()
        guard let recent = store.recent(id), let url = try? store.resolve(recent) else { return false }
        startOnSenko[id] = .now
        if let show { show(url) } else { DeepLinkCoordinator.shared.requestCodeProject(url) }
        return true
    }

    /// Opens the project as `open` does and waits until its workspace's chat is attached: the host, or nil when there
    /// is no such project or it didn't open within `timeout` (`senko-code ask`, Task 9).
    static func openAndAttach(_ ref: DocumentRef, store: CodeStore? = nil, timeout: Duration = .seconds(15),
                              show: ((URL) -> Void)? = nil) async -> CodeEditorHost? {
        guard open(ref, store: store, show: show), let uuid = UUID(uuidString: ref.id) else { return nil }
        return await awaitAttached(CodeProjectID(raw: uuid), timeout: timeout)
    }

    /// The host of `id`'s workspace once its chat is attached, or nil after `timeout`.
    static func awaitAttached(_ id: CodeProjectID, timeout: Duration = .seconds(15)) async -> CodeEditorHost? {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if let host = CodeEditorHost.live(id), host.chat.isOpen { return host }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    /// The tab a workspace of `id` opens on when a chat-list row asked for it: `.senko`, once.
    static func takeStartTab(_ id: CodeProjectID) -> CodePhoneTab? {
        guard let asked = startOnSenko.removeValue(forKey: id), ContinuousClock.now - asked < startTabLifetime else { return nil }
        return .senko
    }
}
