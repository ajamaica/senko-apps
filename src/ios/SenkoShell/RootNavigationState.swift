import SwiftUI
import UIKit

@MainActor final class RootNavigationState: ObservableObject {
    @Published var sessions: [ChatSession] = []
    @Published var folders: [ChatFolder] = []
    @Published var selectedSessionId: String?
    @Published var newSessionRealId: String?
    @Published var activeDraftId: String?
    @Published var isWideLayout = false
    @Published var navigationPath = NavigationPath()
    @Published var currentStackSessionId: String?
    /// The group chat this window shows, opened as a chat is: pushed on the stack, or in the detail column.
    @Published var peopleChatID: String?
    @Published var showSearchBar = false
    @Published var searchText = ""
    @Published var searchMatchedIds: Set<String>?
    @Published var searchMatchSnippets: [String: String] = [:]
    var pendingBackgroundNavigation: (path: NavigationPath, deferredAt: Date)?
    var pendingFolderDraft: (draftId: String, folderId: String)?
    var searchTask: Task<Void, Never>?
    var outgoingPreviewRefreshWork: DispatchWorkItem?
    var sessionRefreshInFlight = false
    var sessionRefreshPending = false
    var isSearching: Bool { !searchText.isEmpty }

    func switchToSession(_ id: String) {
        if isWideLayout { openSession(id) }
        else {
            currentStackSessionId = id
            commitNavigationPath(NavigationPath([id]), animated: false)
        }
    }

    func openSession(_ id: String) {
        dismissSearchIfEmptyOnNavigate()
        if isWideLayout {
            if DraftSessionID.isDraft(id) || DraftSessionID.isDraft(selectedSessionId) {
                newSessionRealId = nil
                activeDraftId = nil
            }
            peopleChatID = nil
            selectedSessionId = id
        } else {
            // A group chat is never left under a chat: Back from the chat leads Home.
            var next = peopleChatID == nil ? pendingBackgroundNavigation?.path ?? navigationPath : NavigationPath()
            next.append(id)
            currentStackSessionId = id
            commitNavigationPath(next, animated: !DraftSessionID.isDraft(id))
        }
    }

    /// Shows a group chat where a chat would show. On the stack it takes the place of whatever is pushed, so Back
    /// leads Home.
    func showPeopleChat(_ id: String) {
        dismissSearchIfEmptyOnNavigate()
        if isWideLayout {
            newSessionRealId = nil
            activeDraftId = nil
            selectedSessionId = nil
            peopleChatID = id
        } else {
            currentStackSessionId = nil
            commitNavigationPath(NavigationPath([PeopleChatDestination(id: id)]), peopleChat: id)
        }
    }

    /// The group chat on screen is gone (left, removed, or another screen was asked for): back to Home.
    func closePeopleChat() {
        guard peopleChatID != nil else { return }
        if isWideLayout { peopleChatID = nil } else { commitNavigationPath(NavigationPath()) }
    }

    /// Every change of the stack goes through here, so a path without a group chat also forgets the one shown.
    func commitNavigationPath(_ newPath: NavigationPath, animated: Bool = true, peopleChat: String? = nil) {
        peopleChatID = peopleChat
        switch BackgroundNavigation.commit(animated: animated, state: UIApplication.shared.applicationState,
                                           reduceMotion: UIAccessibility.isReduceMotionEnabled) {
        case .holdUntilActive:
            pendingBackgroundNavigation = (newPath, Date())
        case .now(let animate):
            pendingBackgroundNavigation = nil
            if animate { withSenkoAnimation(.standard) { navigationPath = newPath } }
            else {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { navigationPath = newPath }
            }
        }
    }

    func flushPendingBackgroundNavigation() {
        guard let pending = pendingBackgroundNavigation else { return }
        switch BackgroundNavigation.flush(heldAt: pending.deferredAt, state: UIApplication.shared.applicationState) {
        case .keep: return
        case .drop: pendingBackgroundNavigation = nil
        case .apply:
            pendingBackgroundNavigation = nil
            commitNavigationPath(pending.path, animated: false, peopleChat: peopleChatID)
        }
    }

    func scheduleSearch() {
        searchTask?.cancel()
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchTask = nil
            searchMatchedIds = nil
            searchMatchSnippets = [:]
            return
        }
        searchTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 300_000_000) }
            catch { return }
            let matches = await ChatStore.shared.searchSessions(query: query)
            guard !Task.isCancelled, let self, searchText.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
            searchMatchedIds = Set(matches.map { $0.session.id })
            searchMatchSnippets = matches.reduce(into: [:]) { snippets, match in
                if !match.titleMatched, let text = match.matchSnippet { snippets[match.session.id] = text }
            }
        }
    }

    func dismissSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchText = ""
        searchMatchedIds = nil
        searchMatchSnippets = [:]
        showSearchBar = false
    }

    func dismissSearchIfEmptyOnNavigate() {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { dismissSearch() }
    }

    func scheduleOutgoingPreviewRefresh() {
        outgoingPreviewRefreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refreshSessionList() }
        outgoingPreviewRefreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func refreshSessionList() {
        guard !sessionRefreshInFlight else {
            sessionRefreshPending = true
            return
        }
        sessionRefreshInFlight = true
        Task {
            repeat {
                sessionRefreshPending = false
                let loadedSessions = await ChatStore.shared.listSessions()
                let loadedFolders = await ChatStore.shared.listFolders()
                sessions = loadedSessions
                folders = loadedFolders
            } while sessionRefreshPending
            sessionRefreshInFlight = false
        }
    }

    @discardableResult
    nonisolated func handleSessionCreatedForPendingFolder(_ note: Notification) -> Task<Void, Never> {
        Task { @MainActor in
            guard let pending = pendingFolderDraft,
                  let session = note.object as? String,
                  let draft = note.userInfo?["draftId"] as? String else { return }
            pendingFolderDraft = nil
            guard draft == pending.draftId else { return }
            _ = await ChatStore.shared.setFolderIfUnfiled(pending.folderId, forSession: session)
            refreshSessionList()
        }
    }

    /// The draft on screen got its stored chat: `window` shows that chat now. Returns its id, or
    /// nil for a chat this window doesn't show.
    @discardableResult
    func draftStored(_ note: Notification, visible: String?, in window: SenkoWindowContext) -> String? {
        guard let draft = note.userInfo?["draftId"] as? String, draft == visible,
              let real = note.object as? String else { return nil }
        activeDraftId = draft
        newSessionRealId = real
        window.showChat(real)
        return real
    }

    func newChatInFolder(_ folderId: String) {
        let draft = DraftSessionID.make()
        pendingFolderDraft = (draft, folderId)
        openSession(draft)
    }

    deinit {
        searchTask?.cancel()
        outgoingPreviewRefreshWork?.cancel()
    }
}
