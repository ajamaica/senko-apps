import Combine
import Foundation
import os
import SwiftUI
import UIKit

/// What the consent sheet asks the person: publish a folder, replace a published app, or delete one.
struct PublishConsentRequest: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case publish
        /// `url` is the address whose contents will be replaced.
        case replace(url: String)
        case delete(url: String)
    }

    let id: UUID
    let kind: Kind
    let chat: String
    let name: String
    /// The guest path of the folder; empty for a delete of an app this chat did not publish.
    let folder: String
    let files: Int
    let bytes: Int
    let showsTerms: Bool

    init(id: UUID = UUID(), kind: Kind, chat: String, name: String, folder: String,
         files: Int = 0, bytes: Int = 0, showsTerms: Bool = false) {
        self.id = id
        self.kind = kind
        self.chat = chat
        self.name = name
        self.folder = folder
        self.files = files
        self.bytes = bytes
        self.showsTerms = showsTerms
    }

    /// Two requests with the same key are the same question, and share one sheet and one answer.
    var key: String {
        switch kind {
        case .publish: return "publish\n\(chat)\n\(folder)"
        case .replace(let url): return "replace\n\(chat)\n\(folder)\n\(url)"
        case .delete(let url): return "delete\n\(url)\n\(name)"
        }
    }
}

enum PublishConsentAnswer: Equatable, Sendable {
    case accepted
    case cancelled
    /// Nobody is there to answer: the app is not in front, it is locked, or the sheet was left unanswered.
    case needsUser
}

/// Shows the consent sheet for a waiting `senko-publish` command and hands back the person's answer.
///
/// The agent has no way to answer: only the sheet's buttons call `answer`. Anything that takes the
/// sheet away without a tap (a swipe, the app going to the background, the lock) is Cancel, so a
/// command never waits on a sheet nobody can see.
@MainActor
final class PublishConsentCoordinator: ObservableObject {
    static let shared = PublishConsentCoordinator(reportsPending: true)

    /// The request on screen, if any. Others wait behind it in arrival order.
    @Published private(set) var current: PublishConsentRequest?

    /// Whether a person can see and answer a sheet right now. Replaced in tests.
    var canAsk: @MainActor () -> Bool
    /// How long a sheet may stay unanswered before the command is told nobody is there.
    var timeout: TimeInterval = 300
    /// Puts the sheet on screen; false when there is nowhere to show it. Replaced in tests.
    var show: @MainActor (PublishConsentRequest) -> Bool
    /// Takes the sheet for a request away, then calls back. Replaced in tests.
    var hide: @MainActor (UUID, @escaping @MainActor @Sendable () -> Void) -> Void
    /// Whether the sheet for a request really is on screen. Replaced in tests.
    var isOnScreen: @MainActor (UUID) -> Bool
    /// How long a sheet has to get on screen. Asking UIKit to present is not proof that it did: the
    /// controller underneath may be going away, and the command would wait five minutes on nothing.
    var confirmAfter: TimeInterval = 2
    /// The pause between one sheet leaving and the next appearing. A second sheet never takes the
    /// first one's place under the person's finger, where a double tap would answer both.
    var gap: TimeInterval = 0.5

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<PublishConsentAnswer, Never>
    }

    private struct Pending {
        let request: PublishConsentRequest
        var waiters: [Waiter]
        var timer: Task<Void, Never>?
    }

    private var pending: [Pending] = [] { didSet { reportPending() } }
    /// True from an answer until its sheet is gone and the pause is over.
    private var switching = false
    private var backgroundObserver: NSObjectProtocol?
    private let reportsPending: Bool
    private let presenter = PublishConsentPresenter()

    /// Read from any thread by tools that can press buttons on screen: they refuse while a sheet waits.
    nonisolated static var sheetIsPending: Bool { pendingFlag.withLock { $0 } }
    private nonisolated static let pendingFlag = OSAllocatedUnfairLock(initialState: false)

    init(canAsk: @escaping @MainActor () -> Bool = PublishConsentCoordinator.someoneCanAnswer,
         observesApp: Bool = true, reportsPending: Bool = false) {
        self.canAsk = canAsk
        self.reportsPending = reportsPending
        show = { _ in false }
        hide = { _, done in done() }
        isOnScreen = { _ in false }
        isOnScreen = { [weak self] in self?.presenter.isOnScreen($0) ?? false }
        show = { [weak self] request in
            guard let self else { return false }
            return self.presenter.show(request) { [weak self] in self?.answer(request.id, $0) }
        }
        hide = { [weak self] id, done in
            guard let self else { return done() }
            self.presenter.hide(id, then: done)
        }
        guard observesApp else { return }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissAll() }
        }
    }

    /// A window is in front and active, and the app lock is not up.
    static func someoneCanAnswer() -> Bool {
        let active = UIApplication.shared.connectedScenes.contains {
            $0 is UIWindowScene && $0.activationState == .foregroundActive
        }
        return active && !SessionLockStore.shared.refreshedAppLock()
    }

    /// How many sheets are showing or waiting to show.
    var waitingCount: Int { pending.count }

    /// Asks the person and waits for the answer. Answers `.needsUser` at once, without showing
    /// anything, when nobody can answer.
    func ask(_ request: PublishConsentRequest) async -> PublishConsentAnswer {
        guard canAsk() else { return .needsUser }
        let waiter = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // The command was stopped before the sheet could show.
                guard !Task.isCancelled else { return continuation.resume(returning: .cancelled) }
                let entry = Waiter(id: waiter, continuation: continuation)
                if let index = pending.firstIndex(where: { $0.request.key == request.key }) {
                    pending[index].waiters.append(entry)
                    return
                }
                let id = request.id
                let seconds = timeout
                let timer = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(1), clock: .continuous)
                    guard !Task.isCancelled else { return }
                    self?.answer(id, .needsUser)
                }
                pending.append(Pending(request: request, waiters: [entry], timer: timer))
                showFront()
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.abandon(waiter) }
        }
    }

    /// The person's answer to the request `id`. Ignored when that request was already answered.
    func answer(_ id: UUID, _ answer: PublishConsentAnswer) {
        guard let index = pending.firstIndex(where: { $0.request.id == id }) else { return }
        let entry = pending.remove(at: index)
        entry.timer?.cancel()
        for waiter in entry.waiters { waiter.continuation.resume(returning: answer) }
        guard current?.id == id else { return }
        current = nil
        // The next request waits until this sheet is fully gone, and a moment longer.
        switching = true
        let pause = gap
        hide(id) { [weak self] in
            Task { @MainActor [weak self] in
                if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
                self?.switching = false
                self?.showFront()
            }
        }
    }

    /// Cancels the sheet on screen and every one waiting: the person left, or the app locked.
    func dismissAll() {
        for id in pending.map(\.request.id) { answer(id, .cancelled) }
    }

    /// A stopped command leaves. The sheet stays only while another command waits on the same question.
    private func abandon(_ waiter: UUID) {
        guard let index = pending.firstIndex(where: { $0.waiters.contains { $0.id == waiter } }) else { return }
        if pending[index].waiters.count == 1 { return answer(pending[index].request.id, .cancelled) }
        guard let position = pending[index].waiters.firstIndex(where: { $0.id == waiter }) else { return }
        pending[index].waiters.remove(at: position).continuation.resume(returning: .cancelled)
    }

    private func showFront() {
        guard current == nil, !switching, let front = pending.first else { return }
        // The person may have left while an earlier sheet was up, and there may be nowhere to show it.
        guard canAsk() else { return answer(front.request.id, .needsUser) }
        current = front.request
        let id = front.request.id
        guard show(front.request) else { return answer(id, .needsUser) }
        let wait = confirmAfter
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, self.current?.id == id, !self.isOnScreen(id) else { return }
            self.answer(id, .needsUser)
        }
    }

    private func reportPending() {
        guard reportsPending else { return }
        let waiting = !pending.isEmpty
        Self.pendingFlag.withLock { $0 = waiting }
    }
}

/// Puts the sheet on top of whatever Senko is showing: the chat, or a sheet or cover already over it.
/// A sheet declared on the window's root view would wait behind those, unseen, until they closed.
@MainActor
final class PublishConsentPresenter: NSObject, UIAdaptivePresentationControllerDelegate {
    private weak var shown: UIViewController?
    private var shownID: UUID?
    private var answer: ((PublishConsentAnswer) -> Void)?

    func show(_ request: PublishConsentRequest, answer: @escaping (PublishConsentAnswer) -> Void) -> Bool {
        guard let top = Self.topController() else { return false }
        let sheet = PublishConsentSheet(request: request, answer: answer).appFontScale()
        let host = UIHostingController(rootView: sheet)
        host.modalPresentationStyle = .pageSheet
        host.presentationController?.delegate = self
        shown = host
        shownID = request.id
        self.answer = answer
        top.present(host, animated: true)
        return true
    }

    func isOnScreen(_ id: UUID) -> Bool {
        shownID == id && shown?.viewIfLoaded?.window != nil && shown?.presentingViewController != nil
    }

    func hide(_ id: UUID, then done: @escaping @MainActor @Sendable () -> Void) {
        guard shownID == id else { return done() }
        shownID = nil
        answer = nil
        guard let shown, shown.presentingViewController != nil else { return done() }
        shown.dismiss(animated: true) { done() }
    }

    /// A swipe down. The sheet also reports its own disappearance; the first of the two counts.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        answer?(.cancelled)
    }

    /// The controller nothing else is presented over, in the active window. Nil when that is a system
    /// alert (a sheet cannot go over one) or when no window is in front.
    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        let windows = scenes.flatMap(\.windows).filter { !$0.isHidden && $0.windowLevel == .normal }
        guard var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController else { return nil }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top is UIAlertController ? nil : top
    }
}
