import Foundation

// The browser confirmations (spec 2026-11-25 §4.4, user decision A): every tab Senko drives, in any chat, panel open or
// not, asks the user before Senko submits, pays or signs in, sends data with a non-GET fetch, clears data or history, or
// closes the other tabs. `BrowserTabPool.execute` asks before it routes an action; the Browser editor host asks for its
// destructive actions. Android twin: browser/BrowserActionGuard.kt (Task 8).
//
// A script (`execute_js`) asks on its card only in the Browser's own chat (a pool that `followsVisibleTab`). In every
// other chat it follows the "Website scripts" row in Settings > Permissions (`scriptPermission`): Allow, the default,
// runs it unasked; Ask first asks once for the chat; Don't allow refuses it.

/// What Senko is about to do that needs the user's yes.
enum BrowserConfirmationReason: Equatable {
    /// A click or Enter that submits a form; `label` is the submit control's label when known.
    case submit(label: String?, host: String)
    /// A click or Enter on a form with a password or payment field (ruling R9), submitting or not.
    case sensitive(host: String)
    /// `execute_js`: script can submit, POST or click in ways the submit check can't see.
    case script(host: String)
    /// A `fetch` whose method isn't GET or HEAD.
    case networkWrite(method: String, host: String)
    case clearData
    case clearHistory
    case closeOtherTabs(count: Int)
}

/// The user's answer. There is no "always allow".
enum BrowserConfirmationAnswer: Equatable {
    case allowed
    case declined
    /// Nobody answered within the timeout (120 s), or the run stopped while waiting: counts as Don't allow.
    case unanswered
}

/// Asks the user. The default is `OffloadBrowserActionConfirmer`; tests inject a fake.
@MainActor
protocol BrowserActionConfirmer: AnyObject {
    func confirm(_ reason: BrowserConfirmationReason) async -> BrowserConfirmationAnswer
}

enum BrowserActionGuard {
    /// How long a card waits for an answer once it shows (spec §4.4: unanswered after 120 s).
    static let answerSeconds: TimeInterval = 120
    /// How long a card may wait in the confirmation queue before it would show: `OffloadPermissionManager.confirm`'s
    /// not-after bound, which is the same timeout the confirmer gives it (`answerSeconds`). Past it the card never shows
    /// and the answer is unanswered.
    static let queueSeconds: TimeInterval = answerSeconds
    /// The permission row a script follows outside the Browser's own chat ("Website scripts").
    static let scriptPermission = "senko-browser-script"

    /// Whether the pool must read the page's submit intent first (a click, or a type; the intent itself is nil for a
    /// type that doesn't end with Enter).
    static func needsIntent(_ input: BrowserActionInput) -> Bool {
        input.action == .click || input.action == .type
    }

    /// Why `input` must ask first, or nil when it runs unasked. In order: `execute_js` always asks (the pool reads this
    /// for a script only in the Browser's own chat; elsewhere the permission row decides); `fetch` asks when
    /// its method isn't GET or HEAD; a click or Enter asks when its intent is sensitive (`.sensitive`) or submits
    /// (`.submit`, also for the `.unknown` intent of a page that didn't answer). Reading actions never ask.
    static func reason(for input: BrowserActionInput, intent: BrowserSubmitIntent?,
                       pageHost: String) -> BrowserConfirmationReason? {
        switch input.action {
        case .executeJS:
            return .script(host: pageHost)
        case .fetch:
            let method = (input.method ?? "GET").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !method.isEmpty, method != "GET", method != "HEAD" else { return nil }
            let target = input.url.map { BrowserInputResolver.displayHost($0) } ?? ""
            return .networkWrite(method: method, host: target.isEmpty ? pageHost : target)
        default:
            guard let intent else { return nil }
            if intent.sensitive { return .sensitive(host: pageHost) }
            if intent.submits { return .submit(label: intent.label, host: pageHost) }
            return nil
        }
    }

    /// Whether `page` is a file Senko keeps in the chat's own workspace (`senko://workspace/...`): a page it wrote
    /// itself, such as a game it is testing. A script Senko runs there asks nobody: the page's code is already
    /// Senko's, and the page reaches no account. Attachments and shared files are the user's and still ask.
    static func isOwnPage(_ page: String) -> Bool {
        guard let url = URL(string: page) else { return false }
        return url.scheme?.lowercased() == "senko" && url.host?.lowercased() == "workspace"
    }

    /// The tool result for an action the user didn't allow (contract `results.declined` / `results.unanswered`);
    /// nil when allowed.
    static func refusal(_ answer: BrowserConfirmationAnswer) -> BrowserActionResult? {
        switch answer {
        case .allowed: return nil
        case .declined: return BrowserActionResult(text: BrowserAsk.Outcome.declined, success: false)
        case .unanswered: return BrowserActionResult(text: BrowserAsk.Outcome.unanswered, success: false)
        }
    }
}

// MARK: - Card

extension ActionConfirmation {
    /// The card for `reason` (user-facing, localized). Task 8 copies this table:
    ///
    /// | reason                     | title                                       | subject                         | detail                          |
    /// |----------------------------|---------------------------------------------|---------------------------------|---------------------------------|
    /// | submit(label, host)        | Allow Senko to submit this form?            | host                            | label, else host                |
    /// | sensitive(host)            | Allow Senko to pay or sign in on {host}?    | host                            | host                            |
    /// | script(host)               | Allow Senko to run a script on {host}?      | host                            | host                            |
    /// | networkWrite(method, host) | Allow Senko to send data to {host}?         | host                            | method ("POST")                 |
    /// | clearData                  | Clear browsing data?                        | Browser                         | History, cookies and site data  |
    /// | clearHistory               | Clear history?                              | Browser                         | Browsing history                |
    /// | closeOtherTabs(count)      | Close {count} other tabs?                   | Browser                         | Only the front tab stays open.  |
    ///
    /// app is always "Browser". An empty host (a blank page) reads "this page". The card hides a detail equal to the
    /// subject.
    static func browser(_ reason: BrowserConfirmationReason) -> ActionConfirmation {
        let app = AppLocalized("Browser")
        func shown(_ host: String) -> String { host.isEmpty ? AppLocalized("this page") : host }
        switch reason {
        case .submit(let label, let host):
            let label = label?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ActionConfirmation(title: AppLocalized("Allow Senko to submit this form?"), app: app,
                                      subject: shown(host), detail: label.flatMap { $0.isEmpty ? nil : $0 } ?? shown(host))
        case .sensitive(let host):
            let h = shown(host)
            return ActionConfirmation(title: AppLocalized("Allow Senko to pay or sign in on \(h)?"), app: app,
                                      subject: h, detail: h)
        case .script(let host):
            let h = shown(host)
            return ActionConfirmation(title: AppLocalized("Allow Senko to run a script on \(h)?"), app: app,
                                      subject: h, detail: h)
        case .networkWrite(let method, let host):
            let h = shown(host)
            return ActionConfirmation(title: AppLocalized("Allow Senko to send data to \(h)?"), app: app,
                                      subject: h, detail: method)
        case .clearData:
            return ActionConfirmation(title: AppLocalized("Clear browsing data?"), app: app, subject: app,
                                      detail: AppLocalized("History, cookies and site data"))
        case .clearHistory:
            return ActionConfirmation(title: AppLocalized("Clear history?"), app: app, subject: app,
                                      detail: AppLocalized("Browsing history"))
        case .closeOtherTabs(let count):
            return ActionConfirmation(title: AppLocalized("Close \(count) other tabs?"), app: app, subject: app,
                                      detail: AppLocalized("Only the front tab stays open."))
        }
    }
}

/// The default confirmer (ruling R3): the reason's card on the offload permission window, queued with the permission
/// requests, 120 s to answer.
@MainActor
final class OffloadBrowserActionConfirmer: BrowserActionConfirmer {
    static let shared = OffloadBrowserActionConfirmer()

    func confirm(_ reason: BrowserConfirmationReason) async -> BrowserConfirmationAnswer {
        await OffloadPermissionManager.shared.confirm(.browser(reason), timeout: BrowserActionGuard.answerSeconds)
    }
}
