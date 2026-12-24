import SwiftUI
import UIKit

struct WindowCandidate: Equatable {
    var id: UUID
    var isKey: Bool
    var isForeground: Bool
    var sessionIds: Set<String>
}

enum WindowRequestTarget {
    /// Picks the one window an app-wide request belongs to. `among` is oldest first.
    static func resolve(origin: String?, among: [WindowCandidate]) -> UUID? {
        if let origin {
            let holders = among.filter { $0.sessionIds.contains(origin) }
            if let match = preferred(in: holders) { return match.id }
        }
        return preferred(in: among)?.id
    }

    private static func preferred(in windows: [WindowCandidate]) -> WindowCandidate? {
        windows.first(where: \.isKey) ?? windows.first(where: \.isForeground) ?? windows.first
    }
}

/// Tracks every live window so a request with no window of its own (a link, a share, a
/// notification tap) is handled by exactly one of them.
@MainActor
final class SenkoWindowRegistry {
    static let shared = SenkoWindowRegistry()

    /// Reads a window's current state. Replaced in tests.
    var candidate: (SenkoWindowContext) -> WindowCandidate = { context in
        let state = context.window?.windowScene?.activationState
        return WindowCandidate(
            id: context.id,
            isKey: context.window?.isKeyWindow == true,
            isForeground: state == .foregroundActive || state == .foregroundInactive,
            sessionIds: context.sessionIds
        )
    }

    private var contexts: [SenkoWindowContext] = []
    private var presentationOwners: [String: UUID] = [:]

    func register(_ context: SenkoWindowContext) {
        guard !contexts.contains(where: { $0.id == context.id }) else { return }
        contexts.append(context)
        publishVisibleChats()
    }

    func unregister(_ context: SenkoWindowContext) {
        contexts.removeAll { $0.id == context.id }
        publishVisibleChats()
    }

    /// Hands every window's chat, oldest window first, to the code that decides what is on screen.
    /// A window showing the app itself (chats and Home), for an app window to hand the screen to as it closes.
    var workspaceSession: UISceneSession? {
        contexts.first { $0.participates && $0.window?.windowScene != nil }?.window?.windowScene?.session
    }

    func publishVisibleChats() {
        var ids: [String] = []
        for context in contexts {
            for id in context.sessionIds.sorted() where !ids.contains(id) { ids.append(id) }
        }
        AIChatViewModel.visibleSessionIds = ids
    }

    /// With nothing registered yet the first window is the target, so cold-launch work that runs
    /// before the window attaches is not dropped.
    func isTarget(_ context: SenkoWindowContext, origin: String?) -> Bool {
        guard context.participates else { return false }
        let live = contexts.filter(\.participates)
        if live.isEmpty { return true }
        return WindowRequestTarget.resolve(origin: origin, among: live.map(candidate)) == context.id
    }

    /// The window a request from chat `origin` belongs to, or nil with no window showing the app.
    func target(origin: String?) -> SenkoWindowContext? {
        let live = contexts.filter(\.participates)
        let id = WindowRequestTarget.resolve(origin: origin, among: live.map(candidate))
        return live.first { $0.id == id }
    }

    /// Whether a window other than `context` is registered and shows the app, or is about to.
    func hasKeptWindow(besides context: SenkoWindowContext) -> Bool {
        contexts.contains { ($0.participates || $0.adopting) && $0.id != context.id }
    }

    /// Whether `context` shows the app-wide presentation named `key`. The first window to ask
    /// while it is active keeps it until it clears or that window closes. Mutates no published
    /// state, so it is safe to call from a `Binding` getter.
    func owns(_ context: SenkoWindowContext, presentation key: String, active: Bool) -> Bool {
        guard active else {
            presentationOwners[key] = nil
            return false
        }
        let live = contexts.filter(\.participates)
        if let owner = presentationOwners[key], live.contains(where: { $0.id == owner }) {
            return owner == context.id
        }
        let owner = WindowRequestTarget.resolve(origin: nil, among: live.map(candidate))
        presentationOwners[key] = owner
        return owner == context.id
    }
}

extension EnvironmentValues {
    @Entry var senkoWindow: SenkoWindowContext? = nil
}
