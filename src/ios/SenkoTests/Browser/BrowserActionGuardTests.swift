import XCTest
@testable import Senko

/// A confirmer that answers at once with `answer` and records what it was asked.
@MainActor
final class FakeBrowserConfirmer: BrowserActionConfirmer {
    var answer: BrowserConfirmationAnswer
    private(set) var asked: [BrowserConfirmationReason] = []

    init(_ answer: BrowserConfirmationAnswer = .allowed) { self.answer = answer }

    /// Runs while each card is "up", before the answer (to change tabs under it).
    var onConfirm: ((BrowserConfirmationReason) -> Void)?

    func confirm(_ reason: BrowserConfirmationReason) async -> BrowserConfirmationAnswer {
        asked.append(reason)
        onConfirm?(reason)
        return answer
    }
}

/// A confirmer whose card stays up until the test answers it. It ignores cancellation, like a user tapping Allow
/// just after the run stopped.
@MainActor
final class GatedBrowserConfirmer: BrowserActionConfirmer {
    private(set) var asked: [BrowserConfirmationReason] = []
    private var waiting: [CheckedContinuation<BrowserConfirmationAnswer, Never>] = []
    var isWaiting: Bool { !waiting.isEmpty }

    func confirm(_ reason: BrowserConfirmationReason) async -> BrowserConfirmationAnswer {
        asked.append(reason)
        return await withCheckedContinuation { waiting.append($0) }
    }

    func answer(_ answer: BrowserConfirmationAnswer) {
        guard !waiting.isEmpty else { return }
        waiting.removeFirst().resume(returning: answer)
    }
}

/// Which `browser_use` actions ask first (spec 2026-11-25 §4.4, user decision A, ruling R9), and the pool's guard in
/// `execute`: a declined or unanswered action never runs.
/// The chat sessions the "Website scripts" permission was asked for.
@MainActor
private final class AskedChats {
    var chats: [String?] = []
}

@MainActor
final class BrowserActionGuardTests: XCTestCase {

    private static func input(_ action: BrowserAction, selector: String? = nil, text: String? = nil,
                              url: String? = nil, script: String? = nil, method: String? = nil,
                              tabId: Int? = nil) -> BrowserActionInput {
        BrowserActionInput(action: action, url: url, selector: selector, text: text, coordinateX: nil, coordinateY: nil,
                           direction: nil, amount: nil, script: script, userAgent: nil, maxDepth: nil, tabId: tabId,
                           method: method)
    }

    // MARK: Pure rule

    func testReasonTable() {
        let submit = BrowserSubmitIntent(submits: true, sensitive: false, label: "Send")
        let sensitive = BrowserSubmitIntent(submits: true, sensitive: true, label: "Sign in")
        let sensitiveOnly = BrowserSubmitIntent(submits: false, sensitive: true, label: nil)
        let none = BrowserSubmitIntent(submits: false, sensitive: false, label: nil)
        let cases: [(String, BrowserActionInput, BrowserSubmitIntent?, BrowserConfirmationReason?)] = [
            ("execute_js asks", Self.input(.executeJS, script: "return 1"), nil, .script(host: "example.com")),
            ("execute_js asks whatever the intent", Self.input(.executeJS, script: "1"), none, .script(host: "example.com")),
            ("fetch POST", Self.input(.fetch, url: "https://api.example.org/x", method: "POST"), nil,
             .networkWrite(method: "POST", host: "api.example.org")),
            ("fetch delete, any case", Self.input(.fetch, url: "https://api.example.org/x", method: "delete"), nil,
             .networkWrite(method: "DELETE", host: "api.example.org")),
            ("fetch GET", Self.input(.fetch, url: "https://api.example.org/x", method: "GET"), nil, nil),
            ("fetch HEAD", Self.input(.fetch, url: "https://api.example.org/x", method: "head"), nil, nil),
            ("fetch, no method", Self.input(.fetch, url: "https://api.example.org/x"), nil, nil),
            ("click submit", Self.input(.click, selector: "#send"), submit, .submit(label: "Send", host: "example.com")),
            ("click submit, no label", Self.input(.click, selector: "#send"),
             BrowserSubmitIntent(submits: true, sensitive: false, label: nil), .submit(label: nil, host: "example.com")),
            ("unknown intent asks", Self.input(.click, selector: "#x"), .unknown, .submit(label: nil, host: "example.com")),
            ("sensitive wins over submit", Self.input(.click, selector: "#in"), sensitive, .sensitive(host: "example.com")),
            ("sensitive without submit", Self.input(.click, selector: "#pw"), sensitiveOnly, .sensitive(host: "example.com")),
            ("Enter submit", Self.input(.type, selector: "#msg", text: "hi\n"), submit, .submit(label: "Send", host: "example.com")),
            ("intent {submits:false}", Self.input(.click, selector: "#a"), none, nil),
            ("click with no intent", Self.input(.click, selector: "#a"), nil, nil),
            ("get_text", Self.input(.getText), nil, nil),
            ("screenshot", Self.input(.screenshot), nil, nil),
            ("find_elements", Self.input(.findElements), nil, nil),
            ("navigate", Self.input(.navigate, url: "https://example.com"), nil, nil),
        ]
        for (name, input, intent, expected) in cases {
            XCTAssertEqual(BrowserActionGuard.reason(for: input, intent: intent, pageHost: "example.com"), expected, name)
        }
    }

    /// Only a click or a type can need the page's submit intent; the pool reads it for those alone.
    func testNeedsIntentOnlyForClickAndType() {
        XCTAssertTrue(BrowserActionGuard.needsIntent(Self.input(.click, selector: "#a")))
        XCTAssertTrue(BrowserActionGuard.needsIntent(Self.input(.type, selector: "#a", text: "x\n")))
        XCTAssertFalse(BrowserActionGuard.needsIntent(Self.input(.getText)))
        XCTAssertFalse(BrowserActionGuard.needsIntent(Self.input(.executeJS, script: "1")))
    }

    // MARK: Card copy

    /// The reason → card mapping Task 8 (Android) copies.
    func testCardForEachReason() {
        func card(_ r: BrowserConfirmationReason) -> (String, String, String) {
            let c = ActionConfirmation.browser(r)
            XCTAssertEqual(c.app, "Browser")
            return (c.title, c.subject, c.detail)
        }
        XCTAssertTrue(card(.submit(label: "Send message", host: "example.com"))
                      == ("Allow Senko to submit this form?", "example.com", "Send message"))
        XCTAssertTrue(card(.submit(label: nil, host: "example.com"))
                      == ("Allow Senko to submit this form?", "example.com", "example.com"))
        XCTAssertTrue(card(.sensitive(host: "shop.example"))
                      == ("Allow Senko to pay or sign in on shop.example?", "shop.example", "shop.example"))
        XCTAssertTrue(card(.script(host: "example.com"))
                      == ("Allow Senko to run a script on example.com?", "example.com", "example.com"))
        XCTAssertTrue(card(.networkWrite(method: "POST", host: "api.example.org"))
                      == ("Allow Senko to send data to api.example.org?", "api.example.org", "POST"))
        XCTAssertTrue(card(.clearData) == ("Clear browsing data?", "Browser", "History, cookies and site data"))
        XCTAssertTrue(card(.clearHistory) == ("Clear history?", "Browser", "Browsing history"))
        XCTAssertTrue(card(.closeOtherTabs(count: 2)) == ("Close 2 other tabs?", "Browser", "Only the front tab stays open."))
        XCTAssertEqual(card(.closeOtherTabs(count: 1)).0, "Close 1 other tab?", "one other tab reads singular")
        XCTAssertTrue(card(.script(host: "")) == ("Allow Senko to run a script on this page?", "this page", "this page"),
                      "a blank page has no host")
    }

    func testOnlyTheChatsOwnWorkspacePagesAreOwnPages() {
        XCTAssertTrue(BrowserActionGuard.isOwnPage("senko://workspace/game/index.html"))
        XCTAssertTrue(BrowserActionGuard.isOwnPage("SENKO://Workspace/a.html"))
        for page in ["senko://attachments/page.html", "senko://shared/page.html", "https://workspace/", "https://shop.example/",
                     "about:blank", ""] {
            XCTAssertFalse(BrowserActionGuard.isOwnPage(page), page)
        }
    }

    // MARK: Pool

    private var pools: [BrowserTabPool] = []

    override func tearDown() async throws {
        for p in pools { for t in p.tabs { _ = p.closeTab(id: t.id) } }
        pools = []
    }

    /// A pool with one tab showing a button that marks `window.__clicked`. It is the Browser's own chat's pool
    /// (`followsVisibleTab`) unless `browserChat` is false, so a script asks on its card.
    private func pagePool(_ confirmer: FakeBrowserConfirmer, browserChat: Bool = true) async throws -> (BrowserTabPool, BrowserUseManager) {
        let p = BrowserTabPool()
        pools.append(p)
        p.confirmer = confirmer
        p.followsVisibleTab = browserChat
        _ = p.newTab(url: nil, forAgent: false)
        let m = try XCTUnwrap(p.activeManager)
        m.webView.loadHTMLString("<form><button id='send' type='button' onclick='window.__clicked=1'>Send</button></form>",
                                 baseURL: URL(string: "https://guard.senko.test/page"))
        for _ in 0..<100 where m.currentURL != "https://guard.senko.test/page" {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        return (p, m)
    }

    func testDeclinedSubmitNeverRuns() async throws {
        let confirmer = FakeBrowserConfirmer(.declined)
        let (p, m) = try await pagePool(confirmer)
        p.submitIntentReader = { _, _ in BrowserSubmitIntent(submits: true, sensitive: false, label: "Send") }
        let r = try await p.execute(action: Self.input(.click, selector: "#send"))
        XCTAssertEqual(r.text, BrowserAsk.Outcome.declined)
        XCTAssertFalse(r.success)
        XCTAssertEqual(confirmer.asked, [.submit(label: "Send", host: "guard.senko.test")])
        let clicked = try await m.webView.evaluateJavaScript("String(window.__clicked)") as? String
        XCTAssertEqual(clicked, "undefined", "the click's page script never ran")
    }

    func testUnansweredScriptNeverRuns() async throws {
        let confirmer = FakeBrowserConfirmer(.unanswered)
        let (p, m) = try await pagePool(confirmer)
        let r = try await p.execute(action: Self.input(.executeJS, script: "window.__clicked = 2; return 1"))
        XCTAssertEqual(r.text, BrowserAsk.Outcome.unanswered)
        XCTAssertFalse(r.success)
        XCTAssertEqual(confirmer.asked, [.script(host: "guard.senko.test")])
        let clicked = try await m.webView.evaluateJavaScript("String(window.__clicked)") as? String
        XCTAssertEqual(clicked, "undefined")
    }

    func testAllowedSubmitRuns() async throws {
        let confirmer = FakeBrowserConfirmer(.allowed)
        let (p, m) = try await pagePool(confirmer)
        p.submitIntentReader = { _, _ in BrowserSubmitIntent(submits: true, sensitive: false, label: "Send") }
        let r = try await p.execute(action: Self.input(.click, selector: "#send"))
        XCTAssertTrue(r.success, r.text)
        XCTAssertEqual(confirmer.asked.count, 1)
        let clicked = try await m.webView.evaluateJavaScript("String(window.__clicked)") as? String
        XCTAssertEqual(clicked, "1")
    }

    /// Reading actions and a click that doesn't submit never ask.
    func testReadingActionsNeverAsk() async throws {
        let confirmer = FakeBrowserConfirmer(.declined)
        let (p, _) = try await pagePool(confirmer)
        p.submitIntentReader = { _, _ in BrowserSubmitIntent(submits: false, sensitive: false, label: nil) }
        for input in [Self.input(.getText), Self.input(.screenshot), Self.input(.findElements, selector: "button"),
                      Self.input(.click, selector: "#send")] {
            let r = try await p.execute(action: input)
            XCTAssertNotEqual(r.text, BrowserAsk.Outcome.declined, input.action.rawValue)
        }
        XCTAssertTrue(confirmer.asked.isEmpty, "\(confirmer.asked)")
    }

    /// The real submit-intent read: the page's button in a form submits (type=button doesn't, so this one uses
    /// a submit button).
    func testRealIntentAsksForSubmitButton() async throws {
        let confirmer = FakeBrowserConfirmer(.declined)
        let (p, m) = try await pagePool(confirmer)
        _ = try await m.webView.evaluateJavaScript(
            "document.body.innerHTML = \"<form onsubmit='window.__clicked=3;return false'><input name=a><input name=b><button id=go>Go on</button></form>\"; 1")
        let r = try await p.execute(action: Self.input(.click, selector: "#go"))
        XCTAssertEqual(r.text, BrowserAsk.Outcome.declined)
        XCTAssertEqual(confirmer.asked, [.submit(label: "Go on", host: "guard.senko.test")])
    }

    // MARK: Fix round 1 (C1, I1)

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition())
    }

    private func flag(_ m: BrowserUseManager) async throws -> String? {
        try await m.webView.evaluateJavaScript("String(window.__clicked)") as? String
    }

    /// C1: two clicks at once on one tab, where the first reveals the form the second submits. The second's intent is
    /// read after the first has run (inside the tab's serial gate), so it asks.
    func testConcurrentClickReadsIntentAfterEarlierAction() async throws {
        let confirmer = FakeBrowserConfirmer(.declined)
        let (p, m) = try await pagePool(confirmer)
        _ = try await m.webView.evaluateJavaScript("""
            document.body.innerHTML = "<button id='continue' type='button'>Continue</button>";
            document.getElementById('continue').onclick = function () {
              document.body.innerHTML = "<form onsubmit='window.__clicked=9;return false'><input name=card><input name=exp>"
                + "<button id='pay'>Pay now</button></form>";
            }; 1
            """)
        let first = Task { try await p.execute(action: Self.input(.click, selector: "#continue", tabId: 0)) }
        let second = Task { try await p.execute(action: Self.input(.click, selector: "#pay", tabId: 0)) }
        let a = try await first.value
        let b = try await second.value
        XCTAssertTrue(a.success, a.text)
        XCTAssertEqual(b.text, BrowserAsk.Outcome.declined, "the second click asked")
        XCTAssertEqual(confirmer.asked, [.submit(label: "Pay now", host: "guard.senko.test")])
        let paid = try await flag(m)
        XCTAssertEqual(paid, "undefined", "the form was never submitted")
    }

    /// C1: the user switches tabs while the card is up. The action runs on the tab the card was about, not the new
    /// front tab.
    func testTabSwitchDuringCardRunsOnAskedTab() async throws {
        let confirmer = GatedBrowserConfirmer()
        let p = BrowserTabPool()
        pools.append(p)
        p.confirmer = confirmer
        p.followsVisibleTab = true
        _ = p.newTab(url: nil, forAgent: false)
        _ = p.newTab(url: nil, forAgent: false)
        let first = try XCTUnwrap(p.tab(0)?.manager), other = try XCTUnwrap(p.tab(1)?.manager)
        first.webView.loadHTMLString("<p>a</p>", baseURL: URL(string: "https://one.senko.test/"))
        other.webView.loadHTMLString("<p>b</p>", baseURL: URL(string: "https://two.senko.test/"))
        try await until { first.currentURL == "https://one.senko.test/" && other.currentURL == "https://two.senko.test/" }
        p.selectedTabId = 0
        let run = Task { try await p.execute(action: Self.input(.executeJS, script: "window.__clicked = 5; return 1")) }
        try await until { confirmer.isWaiting }
        XCTAssertEqual(confirmer.asked, [.script(host: "one.senko.test")])
        p.selectedTabId = 1
        confirmer.answer(.allowed)
        let r = try await run.value
        XCTAssertTrue(r.success, r.text)
        XCTAssertEqual(r.tabId, 0)
        let ranHere = try await flag(first), ranThere = try await flag(other)
        XCTAssertEqual(ranHere, "5")
        XCTAssertEqual(ranThere, "undefined", "the new front tab was never touched")
    }

    /// C1: the asked tab moves to another site while the card is up: Allow doesn't act there.
    func testHostChangeDuringCardDeclines() async throws {
        let confirmer = GatedBrowserConfirmer()
        let (p, m) = try await pagePool(FakeBrowserConfirmer())
        p.confirmer = confirmer
        let run = Task { try await p.execute(action: Self.input(.executeJS, script: "window.__clicked = 6; return 1")) }
        try await until { confirmer.isWaiting }
        m.webView.loadHTMLString("<p>elsewhere</p>", baseURL: URL(string: "https://elsewhere.senko.test/"))
        try await until { m.currentURL == "https://elsewhere.senko.test/" }
        confirmer.answer(.allowed)
        let r = try await run.value
        XCTAssertEqual(r.text, BrowserAsk.Outcome.declined)
        XCTAssertFalse(r.success)
        let ran = try await flag(m)
        XCTAssertEqual(ran, "undefined")
    }

    // MARK: Final review (I2)

    /// The page changes under the card so the same selector now hits a submit with another label: the intent read
    /// again after the Allow differs, so the click is declined, and no second card shows.
    func testDomChangeDuringCardDeclines() async throws {
        let confirmer = GatedBrowserConfirmer()
        let (p, m) = try await pagePool(FakeBrowserConfirmer())
        p.confirmer = confirmer
        _ = try await m.webView.evaluateJavaScript(
            "document.body.innerHTML = \"<form onsubmit='window.__clicked=10;return false'><input name=a><input name=b><button id=go>Save draft</button></form>\"; 1")
        let run = Task { try await p.execute(action: Self.input(.click, selector: "#go")) }
        try await until { confirmer.isWaiting }
        XCTAssertEqual(confirmer.asked, [.submit(label: "Save draft", host: "guard.senko.test")])
        _ = try await m.webView.evaluateJavaScript(
            "document.body.innerHTML = \"<form onsubmit='window.__clicked=11;return false'><input name=a><input name=b><button id=go>Delete account</button></form>\"; 1")
        confirmer.answer(.allowed)
        let r = try await run.value
        XCTAssertEqual(r.text, BrowserAsk.Outcome.declined)
        XCTAssertFalse(r.success)
        XCTAssertEqual(confirmer.asked.count, 1, "declined without a second card")
        let ran = try await flag(m)
        XCTAssertEqual(ran, "undefined", "neither form was submitted")
    }

    /// The same page after the Allow: the intent read again matches, so the click runs.
    func testUnchangedPageAfterAllowRuns() async throws {
        let confirmer = GatedBrowserConfirmer()
        let (p, m) = try await pagePool(FakeBrowserConfirmer())
        p.confirmer = confirmer
        _ = try await m.webView.evaluateJavaScript(
            "document.body.innerHTML = \"<form onsubmit='window.__clicked=12;return false'><input name=a><input name=b><button id=go>Save draft</button></form>\"; 1")
        let run = Task { try await p.execute(action: Self.input(.click, selector: "#go")) }
        try await until { confirmer.isWaiting }
        confirmer.answer(.allowed)
        let r = try await run.value
        XCTAssertTrue(r.success, r.text)
        var ran = try await flag(m)
        for _ in 0..<100 where ran != "12" {
            try await Task.sleep(nanoseconds: 20_000_000)
            ran = try await flag(m)
        }
        XCTAssertEqual(ran, "12", "the form was submitted")
        XCTAssertEqual(confirmer.asked.count, 1)
    }

    // MARK: Approval bound to the control

    /// A login form whose fixed button at (60, 40) is the coordinate click's target.
    private static func loginForm(_ button: String) -> String {
        "document.body.innerHTML = \"<form onsubmit='window.__clicked=30;return false'><input name=user>"
            + "<input type=password name=pw>\(button)</form>\"; 1"
    }
    private static let showPassword = "<button id=c type=button onclick='window.__clicked=31' "
        + "style='position:fixed;left:0;top:0;width:300px;height:120px'>Show password</button>"
    private static let signIn = "<button id=c type=submit "
        + "style='position:fixed;left:0;top:0;width:300px;height:120px'>Sign in</button>"

    private static func clickAt(_ x: Int, _ y: Int) -> BrowserActionInput {
        BrowserActionInput(action: .click, url: nil, selector: nil, text: nil, coordinateX: x, coordinateY: y,
                           direction: nil, amount: nil, script: nil, userAgent: nil, maxDepth: nil, tabId: nil, method: nil)
    }

    /// The control under the point changes from "Show password" (a button in a login form: sensitive, doesn't submit)
    /// to "Sign in" (submit) while the card is up. Both reads give `.sensitive(host)`, but the approval was for the other
    /// control, so the click is declined and nothing is submitted.
    func testCoordinateControlChangeDuringCardDeclines() async throws {
        let confirmer = GatedBrowserConfirmer()
        let (p, m) = try await pagePool(FakeBrowserConfirmer())
        p.confirmer = confirmer
        _ = try await m.webView.evaluateJavaScript(Self.loginForm(Self.showPassword))
        let run = Task { try await p.execute(action: Self.clickAt(60, 40)) }
        try await until { confirmer.isWaiting }
        XCTAssertEqual(confirmer.asked, [.sensitive(host: "guard.senko.test")])
        _ = try await m.webView.evaluateJavaScript(Self.loginForm(Self.signIn))
        confirmer.answer(.allowed)
        let r = try await run.value
        XCTAssertEqual(r.text, BrowserAsk.Outcome.declined)
        XCTAssertFalse(r.success)
        XCTAssertEqual(confirmer.asked.count, 1, "declined without a second card")
        try await Task.sleep(nanoseconds: 200_000_000)
        let ran = try await flag(m)
        XCTAssertEqual(ran, "undefined", "neither button was clicked")
    }

    /// The same "Show password" control after the Allow runs.
    func testCoordinateControlUnchangedAfterAllowRuns() async throws {
        let confirmer = GatedBrowserConfirmer()
        let (p, m) = try await pagePool(FakeBrowserConfirmer())
        p.confirmer = confirmer
        _ = try await m.webView.evaluateJavaScript(Self.loginForm(Self.showPassword))
        let run = Task { try await p.execute(action: Self.clickAt(60, 40)) }
        try await until { confirmer.isWaiting }
        confirmer.answer(.allowed)
        let r = try await run.value
        XCTAssertTrue(r.success, r.text)
        var ran = try await flag(m)
        for _ in 0..<100 where ran != "31" {
            try await Task.sleep(nanoseconds: 20_000_000)
            ran = try await flag(m)
        }
        XCTAssertEqual(ran, "31", "Show password was clicked")
    }

    /// The rule itself: after Allow, only an intent equal in reason, submits, sensitive and label runs.
    func testIntentChangeWithSameReasonDeclines() async throws {
        let confirmer = FakeBrowserConfirmer(.allowed)
        let (p, m) = try await pagePool(confirmer)
        var reads = [BrowserSubmitIntent(submits: false, sensitive: true, label: "Show password"),
                     BrowserSubmitIntent(submits: true, sensitive: true, label: "Sign in")]
        p.submitIntentReader = { _, _ in reads.removeFirst() }
        let r = try await p.execute(action: Self.clickAt(60, 40))
        XCTAssertEqual(r.text, BrowserAsk.Outcome.declined)
        XCTAssertEqual(confirmer.asked, [.sensitive(host: "guard.senko.test")])
        let ran = try await flag(m)
        XCTAssertEqual(ran, "undefined")
    }

    // MARK: Final review (I4)

    /// new_tab from Senko takes the same allow-list as navigate (and Android's R15): http, https, senko and about:blank
    /// open; anything else is refused with Android's wording and opens no tab. Addresses without "://" get https://, so
    /// they load as web addresses.
    func testNewTabRefusesNonWebSchemes() async throws {
        let p = BrowserTabPool()
        pools.append(p)
        for url in ["javascript://%0Aalert(1)", "file:///etc/passwd", "JavaScript://x", "data://text/html,hi", " ftp://example.com "] {
            let r = try await p.execute(action: Self.input(.newTab, url: url))
            XCTAssertFalse(r.success, url)
            let scheme = url.trimmingCharacters(in: .whitespaces).components(separatedBy: ":")[0].lowercased()
            XCTAssertEqual(r.text, "Error: Unsupported URL scheme '\(scheme)'. new_tab opens http, https and senko URLs only.", url)
        }
        XCTAssertTrue(p.tabs.isEmpty, "no refused address opened a tab")
        for url in ["https://example.com", "example.com", "about:blank", "ABOUT:BLANK"] {
            XCTAssertNil(BrowserTabPool.newTabSchemeRefusal(url), url)
        }
        XCTAssertNil(BrowserTabPool.newTabSchemeRefusal("senko://browser/x.png"))
        XCTAssertNil(BrowserTabPool.newTabSchemeRefusal(nil))
        let blank = try await p.execute(action: Self.input(.newTab, url: "about:blank"))
        XCTAssertTrue(blank.success, blank.text)
        XCTAssertEqual(p.tabs.count, 1)
    }

    // MARK: Scripts outside the Browser's own chat

    /// In any other chat a script shows no card: the "Website scripts" permission row decides, asked for the pool's chat.
    func testScriptOutsideBrowserChatFollowsPermissionRow() async throws {
        let confirmer = FakeBrowserConfirmer(.declined)
        let (p, m) = try await pagePool(confirmer, browserChat: false)
        p.sessionId = "chat-1"
        let asked = AskedChats()
        p.scriptPermission = { asked.chats.append($0); return .allowed }
        let allowed = try await p.execute(action: Self.input(.executeJS, script: "window.__clicked = 8; return 1"))
        XCTAssertTrue(allowed.success, allowed.text)
        let ran = try await flag(m)
        XCTAssertEqual(ran, "8")

        p.scriptPermission = { asked.chats.append($0); return .denied("Permission denied: off") }
        let refused = try await p.execute(action: Self.input(.executeJS, script: "window.__clicked = 9; return 1"))
        XCTAssertEqual(refused.text, "Permission denied: off")
        XCTAssertFalse(refused.success)
        let after = try await flag(m)
        XCTAssertEqual(after, "8", "the refused script never ran")
        XCTAssertEqual(asked.chats, ["chat-1", "chat-1"])
        XCTAssertTrue(confirmer.asked.isEmpty, "no card outside the Browser's chat: \(confirmer.asked)")
    }

    /// The other cards still show in every chat: a submit asks outside the Browser's chat too.
    func testSubmitStillAsksOutsideBrowserChat() async throws {
        let confirmer = FakeBrowserConfirmer(.declined)
        let (p, _) = try await pagePool(confirmer, browserChat: false)
        p.scriptPermission = { _ in .allowed }
        p.submitIntentReader = { _, _ in BrowserSubmitIntent(submits: true, sensitive: false, label: "Send") }
        let r = try await p.execute(action: Self.input(.click, selector: "#send"))
        XCTAssertEqual(r.text, BrowserAsk.Outcome.declined)
        XCTAssertEqual(confirmer.asked, [.submit(label: "Send", host: "guard.senko.test")])
    }

    /// The row is Allow until the user changes it, and it is checked here, not as a shell command.
    func testWebsiteScriptsRow() throws {
        let row = try XCTUnwrap(OffloadPermissionManager.commands(code: false).first { $0.name == BrowserActionGuard.scriptPermission })
        XCTAssertEqual(row.name, "senko-browser-script")
        XCTAssertEqual(row.defaultLevel, .bypass)
        XCTAssertTrue(row.showInSettings)
        XCTAssertTrue(row.checkedAtDispatch)
    }

    /// I1: an Allow that lands after the run stopped doesn't act.
    func testAllowAfterStopDoesNotRun() async throws {
        let confirmer = GatedBrowserConfirmer()
        let (p, m) = try await pagePool(FakeBrowserConfirmer())
        p.confirmer = confirmer
        let run = Task { try await p.execute(action: Self.input(.executeJS, script: "window.__clicked = 7; return 1")) }
        try await until { confirmer.isWaiting }
        run.cancel()
        confirmer.answer(.allowed)
        let r = try await run.value
        XCTAssertEqual(r.text, BrowserAsk.Outcome.unanswered)
        XCTAssertFalse(r.success)
        let ran = try await flag(m)
        XCTAssertEqual(ran, "undefined")
    }
}
