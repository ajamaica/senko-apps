import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import XCTest
@testable import Senko

/// Helpers shared by the chat text view contract tests (`docs/cleanroom/ios/chat-markdown-textview.md`).
@MainActor
enum TextViewFixtures {
    static func render(_ markdown: String) -> NSAttributedString {
        renderMarkdownBlocks(MarkdownContent(markdown).blocks)
    }

    /// A visible window in the app's scene.
    static func window(width: CGFloat = 390, height: CGFloat = 800) -> UIWindow {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: .zero)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.isHidden = false
        return window
    }

    /// The text view, `width` wide and 2000 high, at the window's origin, laid out, with one pass run unless `pass` is false.
    static func hosted(_ markdown: String, in window: UIWindow, width: CGFloat = 360,
                       pass: Bool = true) -> SelectableMarkdownTextView {
        let view = SelectableMarkdownTextView()
        view.frame = CGRect(x: 0, y: 0, width: width, height: 2000)
        window.addSubview(view)
        view.attributedText = render(markdown)
        if pass {
            view.layoutIfNeeded()
            view.updateAttachmentViews()
        }
        return view
    }

    /// Sets new text the way the wrapper does after a render: text, then a pass.
    static func show(_ markdown: String, in view: SelectableMarkdownTextView) {
        view.attributedText = render(markdown)
        view.layoutIfNeeded()
        view.updateAttachmentViews()
    }

    static func attachments(in view: UITextView) -> [NSTextAttachment] {
        var found: [NSTextAttachment] = []
        let storage = view.textStorage
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment { found.append(attachment) }
        }
        return found
    }

    static func first<T: NSTextAttachment>(_ type: T.Type, in view: UITextView) throws -> T {
        try XCTUnwrap(attachments(in: view).compactMap { $0 as? T }.first, "no \(T.self) in the text")
    }

    static func view<T: NSTextAttachment>(of type: T.Type, in view: SelectableMarkdownTextView) throws -> UIView {
        let attachment = try first(type, in: view)
        return try XCTUnwrap(view.attachmentViewMap[ObjectIdentifier(attachment)], "no view for \(T.self)")
    }

    /// The box TextKit reports for the first attachment of a kind, in container coordinates.
    static func box<T: NSTextAttachment>(of type: T.Type, in view: UITextView) throws -> CGRect {
        var range = NSRange(location: NSNotFound, length: 0)
        let storage = view.textStorage
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, found, stop in
            if value is T { range = found; stop.pointee = true }
        }
        XCTAssertNotEqual(range.location, NSNotFound)
        let glyphs = view.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        return view.layoutManager.boundingRect(forGlyphRange: glyphs, in: view.textContainer)
    }

    /// The bounding rect of the first occurrence of `text`, in container coordinates.
    static func glyphs(of text: String, in view: UITextView) -> CGRect {
        let range = (view.textStorage.string as NSString).range(of: text)
        XCTAssertNotEqual(range.location, NSNotFound, "\(text) is not in the text")
        let glyphs = view.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        return view.layoutManager.boundingRect(forGlyphRange: glyphs, in: view.textContainer)
    }

    static func index(of text: String, in view: UITextView) -> Int {
        (view.textStorage.string as NSString).range(of: text).location
    }

    static func fits(_ view: UITextView, width: CGFloat) -> CGFloat {
        view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    /// The two recognisers the view adds itself: the last two of its list (rule K5).
    static func ownRecognisers(_ view: UITextView) throws -> (tap: UITapGestureRecognizer, press: UILongPressGestureRecognizer) {
        let all = view.gestureRecognizers ?? []
        XCTAssertGreaterThanOrEqual(all.count, 2)
        return (try XCTUnwrap(all[all.count - 2] as? UITapGestureRecognizer),
                try XCTUnwrap(all[all.count - 1] as? UILongPressGestureRecognizer))
    }

    static func assertPoint(_ point: CGPoint, _ expected: CGPoint, accuracy: CGFloat = 0.01, _ note: String = "",
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(point.x, expected.x, accuracy: accuracy, "x \(note)", file: file, line: line)
        XCTAssertEqual(point.y, expected.y, accuracy: accuracy, "y \(note)", file: file, line: line)
    }

    static func spin(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    @discardableResult
    static func spin(until timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return true
    }

    static func assertRect(_ rect: CGRect, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                           accuracy: CGFloat = 0.01, _ note: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rect.minX, x, accuracy: accuracy, "x \(note)", file: file, line: line)
        XCTAssertEqual(rect.minY, y, accuracy: accuracy, "y \(note)", file: file, line: line)
        XCTAssertEqual(rect.width, width, accuracy: accuracy, "width \(note)", file: file, line: line)
        XCTAssertEqual(rect.height, height, accuracy: accuracy, "height \(note)", file: file, line: line)
    }
}

/// A layout that counts how often it is invalidated.
final class CountingListLayout: UICollectionViewLayout {
    var invalidations = 0
    override func invalidateLayout() {
        invalidations += 1
        super.invalidateLayout()
    }
}

/// The text view inside a row inside the message list, without a data source: the list is only there to be found.
@MainActor
final class TextViewListRig {
    let window: UIWindow
    let list: NoAnimationCollectionView
    let cell: SelfSizingCell
    let text: SelectableMarkdownTextView

    init(_ markdown: String, layout: UICollectionViewLayout, width: CGFloat = 360, cellHeight: CGFloat = 2000) {
        window = TextViewFixtures.window()
        list = NoAnimationCollectionView(frame: window.bounds, collectionViewLayout: layout)
        window.addSubview(list)
        cell = SelfSizingCell(frame: CGRect(x: 0, y: 0, width: width, height: cellHeight))
        list.addSubview(cell)
        text = SelectableMarkdownTextView()
        text.frame = CGRect(x: 0, y: 0, width: width, height: 2000)
        cell.contentView.addSubview(text)
        text.attributedText = TextViewFixtures.render(markdown)
        text.layoutIfNeeded()
        text.updateAttachmentViews()
    }

    func close() { window.isHidden = true }
}

/// A tap recogniser the tests can aim: `point` is in `reference`'s coordinates.
final class StandInTap: UITapGestureRecognizer {
    var point: CGPoint = .zero
    weak var reference: UIView?
    var fixedState: UIGestureRecognizer.State = .ended

    override var state: UIGestureRecognizer.State {
        get { fixedState }
        set { fixedState = newValue }
    }

    override func location(in view: UIView?) -> CGPoint {
        guard let reference else { return point }
        return reference.convert(point, to: view)
    }
}

/// A long-press recogniser the tests can aim, like `StandInTap`.
final class StandInPress: UILongPressGestureRecognizer {
    var point: CGPoint = .zero
    weak var reference: UIView?
    var fixedState: UIGestureRecognizer.State = .began

    override var state: UIGestureRecognizer.State {
        get { fixedState }
        set { fixedState = newValue }
    }

    override func location(in view: UIView?) -> CGPoint {
        guard let reference else { return point }
        return reference.convert(point, to: view)
    }
}

/// Records what a view does to the edit menu.
@MainActor
final class RecordingMenuBuilder: NSObject, UIMenuBuilder {
    enum Step: Equatable {
        case removed(String)
        case insertedAfter(anchor: String, titles: [String])
    }

    private(set) var steps: [Step] = []
    private(set) var inserted: [UIMenu] = []

    var commands: [UICommand] { inserted.flatMap { $0.children.compactMap { $0 as? UICommand } } }

    var system: UIMenuSystem { .context }
    func menu(for identifier: UIMenu.Identifier) -> UIMenu? { nil }
    func action(for identifier: UIAction.Identifier) -> UIAction? { nil }
    func __command(forAction action: Selector, propertyList: Any?) -> UICommand? { nil }
    func replace(menu replacedIdentifier: UIMenu.Identifier, with replacementElements: [UIMenuElement]) {}
    func replace(action replacedIdentifier: UIAction.Identifier, with replacementElements: [UIMenuElement]) {}
    func __replaceCommand(forAction replacedAction: Selector, propertyList: Any?, with replacementElements: [UIMenuElement]) {}
    func insertElements(_ insertedElements: [UIMenuElement], beforeMenu siblingIdentifier: UIMenu.Identifier) {}
    func insertElements(_ insertedElements: [UIMenuElement], afterMenu siblingIdentifier: UIMenu.Identifier) {}
    func insertElements(_ insertedElements: [UIMenuElement], beforeAction siblingIdentifier: UIAction.Identifier) {}
    func insertElements(_ insertedElements: [UIMenuElement], afterAction siblingIdentifier: UIAction.Identifier) {}
    func __insert(_ insertedElements: [UIMenuElement], beforeCommandForAction siblingAction: Selector, propertyList: Any?) {}
    func __insert(_ insertedElements: [UIMenuElement], afterCommandForAction siblingAction: Selector, propertyList: Any?) {}
    func insertElements(_ childElements: [UIMenuElement], atStartOfMenu parentIdentifier: UIMenu.Identifier) {}
    func insertElements(_ childElements: [UIMenuElement], atEndOfMenu parentIdentifier: UIMenu.Identifier) {}
    func remove(action removedIdentifier: UIAction.Identifier) {}
    func __removeCommand(forAction removedAction: Selector, propertyList: Any?) {}
    func replace(menu replacedIdentifier: UIMenu.Identifier, with replacementMenu: UIMenu) {}
    func replaceChildren(ofMenu parentIdentifier: UIMenu.Identifier, from childrenBlock: ([UIMenuElement]) -> [UIMenuElement]) {}
    func insertSibling(_ siblingMenu: UIMenu, beforeMenu siblingIdentifier: UIMenu.Identifier) {}
    func insertSibling(_ siblingMenu: UIMenu, afterMenu siblingIdentifier: UIMenu.Identifier) {
        inserted.append(siblingMenu)
        steps.append(.insertedAfter(anchor: siblingIdentifier.rawValue, titles: siblingMenu.children.map(\.title)))
    }
    func insertChild(_ childMenu: UIMenu, atStartOfMenu parentIdentifier: UIMenu.Identifier) {}
    func insertChild(_ childMenu: UIMenu, atEndOfMenu parentIdentifier: UIMenu.Identifier) {}
    func remove(menu removedIdentifier: UIMenu.Identifier) {
        steps.append(.removed(removedIdentifier.rawValue))
    }
}

/// The painted pixels of a view's own drawing (`draw(_:)` only, no subviews), one pixel per point, on white.
@MainActor
struct DrawnPixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init(drawing view: UIView) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(view.bounds)
            view.draw(view.bounds)
        }
        let cgImage = try XCTUnwrap(image.cgImage)
        width = cgImage.width
        height = cgImage.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        bytes = data
    }

    /// Whether the pixel differs from white.
    func painted(_ x: Int, _ y: Int) -> Bool {
        guard (0..<width).contains(x), (0..<height).contains(y) else { return false }
        let i = (y * width + x) * 4
        return bytes[i] < 250 || bytes[i + 1] < 250 || bytes[i + 2] < 250
    }

    func rgb(_ x: Int, _ y: Int) -> [Int] {
        let i = (y * width + x) * 4
        return [Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])]
    }

    /// The rows painted in column `x`, as closed runs.
    func rows(inColumn x: Int) -> [ClosedRange<Int>] {
        var runs: [ClosedRange<Int>] = []
        var start: Int?
        for y in 0..<height {
            if painted(x, y) {
                if start == nil { start = y }
            } else if let from = start {
                runs.append(from...(y - 1))
                start = nil
            }
        }
        if let from = start { runs.append(from...(height - 1)) }
        return runs
    }

    /// The columns painted in row `y`, as closed runs.
    func columns(inRow y: Int) -> [ClosedRange<Int>] {
        var runs: [ClosedRange<Int>] = []
        var start: Int?
        for x in 0..<width {
            if painted(x, y) {
                if start == nil { start = x }
            } else if let from = start {
                runs.append(from...(x - 1))
                start = nil
            }
        }
        if let from = start { runs.append(from...(width - 1)) }
        return runs
    }
}
