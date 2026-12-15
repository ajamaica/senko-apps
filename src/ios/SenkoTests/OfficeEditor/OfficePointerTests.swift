import UIKit
import XCTest
@testable import Senko

/// Phase 6 Task 4 (SPEC "Wide layout, ribbon, shortcuts and pointer" 8; plan rulings 14 and 15) on the WordCraft
/// page: the pointer's shapes (the I-beam over the pages, the arrow over the grey canvas, the diagonal resize pointer
/// over the selected picture's handle) and the secondary click (the picture's menu, or the text's), in a window of
/// an iPad's size on the iPhone simulator (plan ruling 18).
@MainActor
final class OfficePointerTests: XCTestCase {
    private var root: URL!
    private var store: DocumentStore!
    private var window: UIWindow?

    override func setUp() async throws {
        try requireEnglishStrings()
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        store = DocumentStore(root: root)
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    /// The picture fixture in the editor, its page 1194 wide (the page view: grey beside the page).
    private func openPicture() async throws -> (OfficeEditorModel, DocsCanvasView) {
        let url = try store.create(title: "Picture", template: Data(contentsOf: OfficeFixtures.fixture("08-image.docx")))
        let model = try await WordCraftTestEditor.open(url, store: store)
        let (window, canvas) = WordCraftTestEditor.showCanvas(model, size: CGSize(width: 1194, height: 834))
        self.window = window
        XCTAssertTrue(canvas.becomeFirstResponder())
        WordCraftTestEditor.settle(window)
        return (model, canvas)
    }

    /// The selected picture's frame in the canvas's coordinates.
    private func pictureFrame(_ canvas: DocsCanvasView) throws -> CGRect {
        let picture = try XCTUnwrap(canvas.session.selectedPicture)
        let page = canvas.viewPoint(picture.frame.origin, page: picture.page)
        let end = canvas.viewPoint(CGPoint(x: picture.frame.maxX, y: picture.frame.maxY), page: picture.page)
        return CGRect(x: page.x, y: page.y, width: end.x - page.x, height: end.y - page.y)
    }

    private static func titles(_ elements: [UIMenuElement]) -> [String] {
        elements.map { ($0 as? UIAction)?.title ?? ($0 as? UIMenu)?.title ?? "?" }
    }

    // MARK: Pointer shapes (ruling 14)

    func testPointerTargets() async throws {
        let (model, canvas) = try await openPicture()
        let page = canvas.viewPoint(CGPoint(x: 100, y: 80), page: 0)
        XCTAssertEqual(canvas.pointerTarget(at: page), .text, "the page")
        let left = canvas.viewPoint(CGPoint(x: 0, y: 80), page: 0)
        XCTAssertEqual(canvas.pointerTarget(at: CGPoint(x: left.x - 8, y: left.y)), .canvas, "left of the page")
        _ = try await WordCraftTestEditor.selectPicture(model)
        let frame = try pictureFrame(canvas)
        XCTAssertEqual(canvas.pointerTarget(at: CGPoint(x: frame.midX, y: frame.midY)), .picture)
        // The handle: its 22 pt circle on the bottom-right corner, only while the picture is selected.
        XCTAssertEqual(canvas.pointerTarget(at: CGPoint(x: frame.maxX, y: frame.maxY)), .pictureHandle)
        XCTAssertEqual(canvas.pointerTarget(at: CGPoint(x: frame.maxX + 7, y: frame.maxY + 7)), .pictureHandle, "inside the circle")
        XCTAssertNotEqual(canvas.pointerTarget(at: CGPoint(x: frame.maxX + 10, y: frame.maxY + 10)), .pictureHandle, "outside it")
        canvas.session.tap(page: 0, at: CGPoint(x: 560, y: 760))
        await canvas.session.idle()
        XCTAssertNil(canvas.session.selectedPicture)
        XCTAssertNotEqual(canvas.pointerTarget(at: CGPoint(x: frame.maxX, y: frame.maxY)), .pictureHandle, "no handle once it is put down")
    }

    func testThePagesShowAVerticalBeamAndTheHandleADiagonalResizePointer() async throws {
        let (model, canvas) = try await openPicture()
        let interaction = try XCTUnwrap(canvas.interactions.compactMap { $0 as? UIPointerInteraction }.first)
        let delegate = try XCTUnwrap(interaction.delegate)
        let text = canvas.viewPoint(CGPoint(x: 100, y: 80), page: 0)
        let textRegion = UIPointerRegion(rect: CGRect(x: text.x - 2, y: text.y - 2, width: 4, height: 4))
        let beam = try XCTUnwrap(delegate.pointerInteraction?(interaction, styleFor: textRegion))
        XCTAssertTrue(beam.accessories.isEmpty, "a plain I-beam")
        XCTAssertEqual(canvas.pointerBeamLength, 11 * 1.2 * canvas.pageZoom, accuracy: 8, "about a line of text")
        let left = canvas.viewPoint(CGPoint(x: 0, y: 80), page: 0)
        XCTAssertNil(delegate.pointerInteraction?(interaction, styleFor: UIPointerRegion(rect: CGRect(x: left.x - 10, y: left.y - 2, width: 4, height: 4))),
                     "the system arrow over the canvas")

        _ = try await WordCraftTestEditor.selectPicture(model)
        let frame = try pictureFrame(canvas)
        let handle = UIPointerRegion(rect: CGRect(x: frame.maxX - 2, y: frame.maxY - 2, width: 4, height: 4))
        let style = try XCTUnwrap(delegate.pointerInteraction?(interaction, styleFor: handle))
        let positions = style.accessories.map { [$0.position.offset, $0.position.angle] }
        let expected: [UIPointerAccessory.Position] = [.topLeft, .bottomRight]
        XCTAssertEqual(positions, expected.map { [$0.offset, $0.angle] }, "arrows to the top left and the bottom right")
    }

    // MARK: Secondary click (ruling 15)

    func testSecondaryClickOnAPictureOffersItsActions() async throws {
        let (model, canvas) = try await openPicture()
        let recognizer = canvas.secondaryClickRecognizer
        XCTAssertEqual(recognizer.buttonMaskRequired, .secondary)
        XCTAssertFalse(recognizer.cancelsTouchesInView, "the platform's own handling still gets the click")
        _ = try await WordCraftTestEditor.selectPicture(model)
        let frame = try pictureFrame(canvas)
        canvas.secondaryClick(at: CGPoint(x: frame.midX, y: frame.midY))
        let menu = try XCTUnwrap(canvas.editMenuInteraction(UIEditMenuInteraction(delegate: nil),
                                                            menuFor: UIEditMenuConfiguration(identifier: nil, sourcePoint: .zero),
                                                            suggestedActions: [UIAction(title: "Copy") { _ in }]))
        XCTAssertEqual(Self.titles(menu.children), ["Alt Text", "Replace", "Delete", "Copy"], "the picture's actions, then the platform's")
    }

    /// A secondary click on text puts the caret there (the picture is put down) and opens the text menu.
    func testSecondaryClickOnTextMovesTheCaretThere() async throws {
        let (model, canvas) = try await openPicture()
        _ = try await WordCraftTestEditor.selectPicture(model)
        XCTAssertNotNil(canvas.session.selectedPicture)
        let point = canvas.viewPoint(CGPoint(x: 560, y: 760), page: 0)
        XCTAssertEqual(canvas.pointerTarget(at: point), .text)
        canvas.secondaryClick(at: point)
        await canvas.session.idle()
        XCTAssertNil(canvas.session.selectedPicture, "the picture is put down")
        XCTAssertTrue(canvas.session.isCollapsed, "a caret where the click was")
    }

    /// Zoomed in to twice the fit, the selected picture, its handle and the text are still found where they are drawn.
    func testPointerTargetsAtTwiceTheFit() async throws {
        let (model, canvas) = try await openPicture()
        _ = try await WordCraftTestEditor.selectPicture(model)
        let before = try pictureFrame(canvas)
        let offsetBefore = canvas.contentOffset
        canvas.zoom(to: 2, at: CGPoint(x: before.midX, y: before.midY))
        let frame = try pictureFrame(canvas)
        XCTAssertEqual(frame.width, 2 * before.width, accuracy: 0.5)
        XCTAssertEqual(canvas.pointerTarget(at: CGPoint(x: frame.midX, y: frame.midY)), .picture)
        XCTAssertEqual(canvas.pointerTarget(at: CGPoint(x: frame.maxX, y: frame.maxY)), .pictureHandle)
        // The picture stays at the height the zoom was centred on (sideways the page now starts at the window's edge).
        XCTAssertEqual(frame.midY - canvas.contentOffset.y, before.midY - offsetBefore.y, accuracy: 1)
        XCTAssertTrue(canvas.bounds.contains(CGPoint(x: frame.midX, y: frame.midY)), "the picture is on screen")
        canvas.zoom(to: 1, at: CGPoint(x: frame.midX, y: frame.midY))
    }

    /// Pinch to zoom is the canvas's own (it draws the tiles again at the new scale), not the scroll view's.
    func testTheScrollViewsOwnZoomStaysOff() async throws {
        let (_, canvas) = try await openPicture()
        XCTAssertEqual(canvas.maximumZoomScale, 1)
        XCTAssertEqual(canvas.minimumZoomScale, 1)
        XCTAssertTrue(canvas.pinchGestureRecognizer == nil || canvas.pinchGestureRecognizer?.isEnabled == false)
    }
}
