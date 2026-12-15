import SwiftUI
import XCTest
@testable import Senko

/// "Open in browser" shows where the user is going and opens what they see:
/// a confirmation names the host and shows the whole address, and the page
/// opened with the browser's data has its address, not a title, in the bar.
@MainActor
final class OpenInBrowserTests: XCTestCase {
    private let bank = URL(string: "https://bank.example/transfer?to=made-up&amount=9")!

    func testTheConfirmationNamesTheHostAndShowsTheWholeAddress() {
        XCTAssertEqual(OpenInBrowserConfirmation.shownHost(bank), "bank.example")
        XCTAssertEqual(OpenInBrowserConfirmation.shownAddress(bank), bank.absoluteString)
        XCTAssertEqual(OpenInBrowserConfirmation.title(bank), AppLocalized("Open \("bank.example") in browser?"))
        XCTAssertEqual(OpenInBrowserConfirmation.shownHost(URL(string: "about:blank#x")!), "about:blank#x", "no host: the address")
        XCTAssertEqual(TerminalPrefill.displayed("caf\u{E9}.example\u{202E}"), "caf⟨U+00E9⟩.example⟨U+202E⟩",
                       "anything outside printable ASCII is shown as its code")
    }

    func testTheEnglishTitle() throws {
        try XCTSkipUnless(AppBundle.locale.language.languageCode?.identifier == "en", "English wording only")
        XCTAssertEqual(OpenInBrowserConfirmation.title(bank), "Open bank.example in browser?")
    }

    func testPagesOpenedFromARecordOrTheConfirmationShowTheirAddress() {
        XCTAssertTrue(SenkoLinkPreviewView(url: bank, browserPool: nil, showsAddress: true).showsAddress)
        XCTAssertTrue(SenkoLinkPreviewView(url: bank, browserPool: nil, privateData: true).showsAddress, "a recorded page too")
        XCTAssertFalse(SenkoLinkPreviewView(url: bank, browserPool: nil).showsAddress, "a tapped link keeps its title")
    }

    /// Hosted: the confirmation shows the whole address, and a second request
    /// while it shows is dropped. about: only, so nothing is fetched.
    func testTheConfirmationShowsTheAddressAndKeepsTheFirstRequest() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let driver = Driver()
        let window = host.host(Harness(driver: driver), settleFor: 0.5)
        let target = URL(string: "about:blank#made-up")!
        driver.request = target
        for _ in 0..<10 where host.node(id: "open-in-browser-address", in: window) == nil { host.settle(window, 0.5) }
        XCTAssertEqual(host.node(id: "open-in-browser-address", in: window)?.label, target.absoluteString)
        XCTAssertNotNil(host.node(AppLocalized("Open"), in: window))
        XCTAssertNotNil(host.node(AppLocalized("Cancel"), in: window))
        driver.request = URL(string: "about:blank#second")!
        host.settle(window, 0.6)
        XCTAssertEqual(host.node(id: "open-in-browser-address", in: window)?.label, target.absoluteString,
                       "a second request while one shows is dropped, never swapped in")
    }

    /// Hosted: the page opened after the confirmation has its address in the bar.
    func testThePageOpenedShowsItsAddressInTheBar() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let window = host.host(SenkoLinkPreviewView(url: URL(string: "about:blank#made-up")!, browserPool: nil, showsAddress: true),
                               settleFor: 1.5)
        XCTAssertNotNil(host.node(id: "preview-address", in: window))
        XCTAssertNil(host.node(id: "preview-title", in: window), "no page title stands in for the address")
    }

    /// The page is presented from the confirmation's dismissal: "Open" holds the
    /// address, the dismissal shows it, and requests are taken again after.
    func testTheConfirmedAddressOpensWhenTheConfirmationHasGone() {
        var flow = OpenInBrowserFlowState()
        XCTAssertTrue(flow.receive(bank))
        XCTAssertFalse(flow.receive(URL(string: "https://other.example/")!), "dropped while asking")
        flow.confirm()
        XCTAssertNil(flow.asking)
        XCTAssertNil(flow.opened, "not before the confirmation has gone")
        XCTAssertFalse(flow.receive(URL(string: "https://other.example/")!), "dropped while the address waits")
        XCTAssertEqual(flow.confirmationDismissed(), bank)
        XCTAssertEqual(flow.opened, bank, "the confirmed address, exactly")
        XCTAssertFalse(flow.isBusy)
        flow.opened = nil
        XCTAssertTrue(flow.receive(bank), "a later request is taken")
        XCTAssertNil(flow.confirmationDismissed(), "swiped away or cancelled: reported as a cancel")
        XCTAssertNil(flow.opened, "nothing opens")
        XCTAssertTrue(flow.receive(bank), "and the flow takes requests again")
    }

    /// "Open" answers only half a second after the sheet appears.
    func testOpenIsArmedAfterHalfASecond() {
        XCTAssertEqual(OpenInBrowserConfirmation.armDelay, .milliseconds(500))
    }

    private final class Driver: ObservableObject { @Published var request: URL? }

    private struct Harness: View {
        @ObservedObject var driver: Driver
        var body: some View { Color.clear.openInBrowserFlow($driver.request) }
    }
}
