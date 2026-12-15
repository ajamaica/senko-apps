import XCTest
import SwiftUI
@testable import Senko

/// Shared fixtures: src/shared/blocks/contact/fixtures (Android: ContactBlockTest).
final class ContactBlockTests: XCTestCase {
    func testFixtureCases() throws {
        for c in try SharedBlockFixtures.blockCases("contact") {
            let b = ContactBlock.parse(c.body)
            guard let e = c.expect else { XCTAssertNil(b, c.name); continue }
            let block = try XCTUnwrap(b, c.name)
            XCTAssertEqual(block.kind.rawValue, e.fixtureString("kind"), c.name)
            XCTAssertEqual(block.name, e.fixtureString("name"), c.name)
            XCTAssertEqual(block.subtitle, e.fixtureString("subtitle"), c.name)
            XCTAssertEqual(block.phone, e.fixtureString("phone"), c.name)
            XCTAssertEqual(block.email, e.fixtureString("email"), c.name)
            XCTAssertEqual(block.address, e.fixtureString("address"), c.name)
            XCTAssertEqual(block.hours, e.fixtureString("hours"), c.name)
            XCTAssertEqual(block.url?.absoluteString, e.fixtureString("url"), c.name)
            XCTAssertEqual(block.dialURL?.absoluteString, e.fixtureString("dial"), c.name)
            XCTAssertEqual(block.mailtoURL?.absoluteString, e.fixtureString("mailto"), c.name)
            XCTAssertEqual(block.mapsURL?.absoluteString, e.fixtureString("maps_ios"), c.name)
        }
    }

    func testButtonsFollowContractOrder() throws {
        let first = try XCTUnwrap(SharedBlockFixtures.blockCases("contact").first)
        let b = try XCTUnwrap(ContactBlock.parse(first.body))
        XCTAssertEqual(ContactCardModel.buttons(b).map(\.button), [.call, .email, .directions, .website])
        let nameOnly = try XCTUnwrap(ContactBlock.parse(#"{"name":"N"}"#))
        XCTAssertTrue(ContactCardModel.buttons(nameOnly).isEmpty)
        XCTAssertEqual(ContactCardModel.cardHeight(for: nameOnly), 12 + 44)
    }

    /// Call and Website stay in one 48 row at the default size; Call, Directions and Website do not fit whole at their
    /// own size in thirds of the Duo outer row (labels never shrink), so they stack, as four buttons do.
    func testButtonsRowOrStack() throws {
        let two = try XCTUnwrap(ContactBlock.parse(#"{"name":"N","phone":"+1 555 0100","url":"https://example.com"}"#))
        XCTAssertEqual(ContactCardModel.buttons(two).count, 2)
        XCTAssertFalse(ContactCardModel.stacksButtons(two))
        XCTAssertEqual(ContactCardModel.cardHeight(for: two, stacked: false), 12 + 44 + 48 + 16)
        let three = try XCTUnwrap(ContactBlock.parse(#"{"name":"N","phone":"+1 555 0100","address":"1 Main St","url":"https://example.com"}"#))
        XCTAssertEqual(ContactCardModel.buttons(three).count, 3)
        XCTAssertTrue(ContactCardModel.stacksButtons(three))
        let stackedButtons: CGFloat = 3 * 48 + 2 * 6
        XCTAssertEqual(ContactCardModel.cardHeight(for: three, stacked: true), 12 + 44 + 36 + stackedButtons + 16)
        let first = try XCTUnwrap(SharedBlockFixtures.blockCases("contact").first)
        let four = try XCTUnwrap(ContactBlock.parse(first.body))
        XCTAssertTrue(ContactCardModel.stacksButtons(four))
        XCTAssertEqual(ContactCardModel.buttonsHeight(count: 4, stacked: true), 4 * 48 + 3 * 6)
    }

    /// A stacked button's label wraps in a row narrower than the reference width instead of truncating: at 60 pt the
    /// Directions label takes more height than one line, in the row form it keeps one line.
    @MainActor func testStackedLabelWrapsAtANarrowWidth() {
        func height(stacked: Bool) -> CGFloat {
            let view = ContactActionButton(button: .directions, stacked: stacked, action: {})
            return UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 60, height: 1000)).height
        }
        let oneLine = height(stacked: false)
        XCTAssertGreaterThan(height(stacked: true), oneLine + 4, "the stacked label wraps onto another line")
    }

    /// At the largest text size in a narrow card the stacked labels wrap: each button grows past 48, the card's measured
    /// height grows with them, and the drawn stack fits inside it (no button clipped, none overlapping the next).
    @MainActor func testStackedButtonsGrowWithWrappedLabelsAndFitTheCard() throws {
        let saved = SenkoType.appSizeCategory
        defer { SenkoType.appSizeCategory = saved }
        SenkoType.appSizeCategory = { .accessibilityExtraExtraExtraLarge }
        let first = try XCTUnwrap(SharedBlockFixtures.blockCases("contact").first)
        let four = try XCTUnwrap(ContactBlock.parse(first.body))
        let width: CGFloat = 160
        let measured = ContactCardModel.buttonsHeight(for: four, stacked: true, width: width)
        XCTAssertGreaterThan(measured, ContactCardModel.buttonsHeight(count: 4, stacked: true),
                             "wrapped labels make the stack taller than four 48 buttons")
        let actions = RichCardActions(language: "contact", messageId: nil, isHistory: false) { _ in .sent }
        let view = ContactActionStack(block: four, actions: actions, stacked: true)
            .frame(width: width)
            .environment(\.dynamicTypeSize, .accessibility5)
        let drawn = UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 4000)).height
        XCTAssertGreaterThan(drawn, ContactCardModel.buttonsHeight(count: 4, stacked: true), "the drawn buttons grew too")
        XCTAssertLessThanOrEqual(drawn, measured + 2, "the card's height holds every button")
    }

    /// The card's own height (`cardHeight`, what the attachment is made with) holds the card as drawn at the narrowest
    /// row it is laid out in, at the largest text size: the whole card is rendered there and its natural height compared.
    @MainActor func testCardHeightHoldsTheCardDrawnAtTheNarrowestRowAndLargestText() throws {
        let saved = SenkoType.appSizeCategory
        defer { SenkoType.appSizeCategory = saved }
        SenkoType.appSizeCategory = { .accessibilityExtraExtraExtraLarge }
        let first = try XCTUnwrap(SharedBlockFixtures.blockCases("contact").first)
        let four = try XCTUnwrap(ContactBlock.parse(first.body))
        let row = ContactCardModel.narrowestRowWidth
        XCTAssertLessThan(row, ContactCardModel.referenceRowWidth)
        let actions = RichCardActions(language: "contact", messageId: nil, isHistory: false) { _ in .sent }
        // The card's 12 side padding each side around the row the buttons are measured in.
        let width = row + 24
        let card = ContactCardView(block: four, actions: actions)
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.dynamicTypeSize, .accessibility5)
        let drawn = UIHostingController(rootView: card).sizeThatFits(in: CGSize(width: width, height: 4000)).height
        let stacked = ContactCardModel.stacksButtons(four)
        XCTAssertTrue(stacked, "four buttons stack at the largest size")
        XCTAssertGreaterThan(drawn, ContactCardModel.buttonsHeight(count: 4, stacked: true), "the card drew its stack")
        XCTAssertLessThanOrEqual(drawn, ContactCardModel.cardHeight(for: four, stacked: stacked) + 2,
                                 "the card's height holds the card drawn at \(width)")
    }

    func testPercentEncodingKeepsOnlyUnreserved() {
        XCTAssertEqual(ContactBlock.percentEncode("a-._~ /?&é😀"), "a-._~%20%2F%3F%26%C3%A9%F0%9F%98%80")
    }

    func testRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "contact") == ContactBlockRenderer.self)
    }
}
