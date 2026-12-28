import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Rows that open to show more: closed content is not read, the row says whether it is open, and the closed row
/// takes no more room than the row itself.
@MainActor
final class ExpandingRowsTests: XCTestCase {
    // MARK: Chat waits

    func testWaitsAreReadOnlyWhileTheBannerIsOpen() throws {
        try exposeAccessibility()
        let controller = host(ChatWaits(sessionId: "s1", scheduler: try scheduler(note: "Review the PR")))
        let banner = { try XCTUnwrap(self.button(containing: "Waiting", in: controller.view)) }
        XCTAssertEqual(try banner().accessibilityValue, AppLocalized("Collapsed"))
        XCTAssertNil(button(containing: AppLocalized("Cancel"), in: controller.view))

        XCTAssertTrue(try banner().accessibilityActivate())
        settle(controller)
        XCTAssertEqual(try banner().accessibilityValue, AppLocalized("Expanded"))
        XCTAssertNotNil(button(containing: AppLocalized("Cancel"), in: controller.view))
        XCTAssertTrue(labels(in: controller.view).contains { $0.contains("Review the PR") })

        XCTAssertTrue(try banner().accessibilityActivate())
        settle(controller)
        XCTAssertEqual(try banner().accessibilityValue, AppLocalized("Collapsed"))
        XCTAssertNil(button(containing: AppLocalized("Cancel"), in: controller.view))
        XCTAssertFalse(labels(in: controller.view).contains { $0.contains("Review the PR") })
    }

    /// The closed waits add no gap under the banner.
    func testClosedWaitsAreAsTallAsTheBanner() throws {
        let waits = ChatWaits(sessionId: "s1", scheduler: try scheduler(note: "Review the PR"))
        let banner = SenkoBanner(text: Text(verbatim: "Waiting"), symbol: "hourglass") {
            Color.clear.frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
        }
        XCTAssertEqual(height(waits), height(banner), accuracy: 0.5)
    }

    // MARK: Home reminders

    func testHomeShowsThreeRemindersClosedAndAllOpen() throws {
        try exposeAccessibility()
        let controller = host(SenkoHomeReminderRows(reminders: reminders(5)))
        func shown() -> [Int] {
            let labels = labels(in: controller.view)
            return (1...5).filter { number in labels.contains { $0.contains("Reminder \(number)") } }
        }
        XCTAssertEqual(shown(), [1, 2, 3])

        XCTAssertTrue(try XCTUnwrap(button(containing: "See all", in: controller.view)).accessibilityActivate())
        settle(controller)
        XCTAssertEqual(shown(), [1, 2, 3, 4, 5])

        XCTAssertTrue(try XCTUnwrap(button(containing: "Show less", in: controller.view)).accessibilityActivate())
        settle(controller)
        XCTAssertEqual(shown(), [1, 2, 3])
        XCTAssertNotNil(button(containing: "See all", in: controller.view))
    }

    /// Closed: three rows, one gap and the button. Open: the two other rows, spaced as the first three are.
    func testHomeReminderRowsKeepTheirSpacing() throws {
        try exposeAccessibility()
        let gap: CGFloat = 8
        let three = height(SenkoHomeReminderRows(reminders: reminders(3)))
        let row = (three - 2 * gap) / 3
        let model = HeightModel()
        let controller = host(HeightProbe(model: model, content: SenkoHomeReminderRows(reminders: reminders(5))))
        let closed = model.heights.last ?? 0
        XCTAssertEqual(closed, three + gap + SenkoControl.hitArea, accuracy: 1)

        model.heights = []
        XCTAssertTrue(try XCTUnwrap(button(containing: "See all", in: controller.view)).accessibilityActivate())
        let expected = closed + 2 * (row + gap)
        // The reveal can outlast one settle on a busy simulator: wait for it to arrive.
        for _ in 0..<10 where abs((model.heights.last ?? 0) - expected) > 1 { settle(controller) }
        let open = model.heights.last ?? 0
        XCTAssertEqual(open, expected, accuracy: 1)
        XCTAssertTrue(model.heights.contains { $0 > closed + 1 && $0 < open - 1 }, "the rows are revealed: \(model.heights)")
    }

    // MARK: Support

    private final class HeightModel: ObservableObject { var heights: [CGFloat] = [] }

    private struct HeightProbe<Content: View>: View {
        let model: HeightModel
        let content: Content
        var body: some View {
            VStack(spacing: 0) {
                content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.heights.append($0) }
                Spacer(minLength: 0)
            }
        }
    }

    private final class Memory: WaitPersistence {
        var data: Data?
        func read() -> Data? { data }
        func write(_ new: Data) { data = new }
    }
    private final class Quiet: WaitChecker, WaitResumer, WaitNotifier, WaitRefreshScheduler {
        func run(sessionId: String, command: String) async -> (exit: Int, output: String) { (1, "") }
        func resume(sessionId: String,
                    content: @escaping @Sendable @MainActor () -> (hiddenNote: String, visibleText: String)?) async -> WaitResumeResult {
            .nothingToSend
        }
        func schedule(_ wait: Wait, at: Date, title: String, body: String) {}
        func remove(waitIds: [String]) {}
        func post(sessionId: String, title: String, body: String) {}
        func submit(earliest: Date?) {}
    }

    private func scheduler(note: String) throws -> WaitScheduler {
        let quiet = Quiet()
        let scheduler = WaitScheduler(store: WaitStore(persistence: Memory()), clock: { 1_000_000 }, checker: quiet,
                                      resumer: quiet, notifier: quiet, refresh: quiet, isForeground: { false })
        _ = try scheduler.create(.wait(seconds: 600, note: note), sessionId: "s1").get()
        return scheduler
    }

    private func reminders(_ count: Int) -> [SenkoHomeReminder] {
        (1...count).map { SenkoHomeReminder(id: "\($0)", title: "Reminder \($0)", date: Date(timeIntervalSince1970: 2_000_000_000)) }
    }

    private func height(_ view: some View) -> CGFloat {
        UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 320, height: UIView.layoutFittingExpandedSize.height)).height
    }

    private func host<V: View>(_ view: V) -> UIHostingController<V> {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 700))
        addTeardownBlock { @MainActor in window.isHidden = true }
        let controller = UIHostingController(rootView: view)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        settle(controller)
        return controller
    }

    private func settle(_ controller: UIViewController) {
        controller.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        controller.view.layoutIfNeeded()
    }

    private func button(containing label: String, in view: UIView) -> NSObject? {
        nodes(in: view).first { $0.accessibilityTraits.contains(.button) && $0.accessibilityLabel?.contains(label) == true }
    }

    private func labels(in view: UIView) -> [String] { nodes(in: view).compactMap(\.accessibilityLabel) }

    private func nodes(in view: UIView) -> [NSObject] {
        var found: [NSObject] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: NSObject) {
            guard seen.insert(ObjectIdentifier(object)).inserted else { return }
            if object.isAccessibilityElement { found.append(object) }
            if let view = object as? UIView { view.subviews.forEach(walk) }
            (object.accessibilityElements ?? []).compactMap { $0 as? NSObject }.forEach(walk)
            let count = object.accessibilityElementCount()
            if count != NSNotFound {
                (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject }.forEach(walk)
            }
        }
        walk(view)
        return found
    }

    /// Hosted unit tests expose no accessibility nodes without this (as `StyleComponentTests`; tests only).
    private func exposeAccessibility() throws {
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        guard let handle = dlopen(root + "/usr/lib/libAccessibility.dylib", RTLD_LOCAL),
              let get = dlsym(handle, "_AXSAutomationEnabled"), let set = dlsym(handle, "_AXSSetAutomationEnabled") else {
            throw XCTSkip("accessibility automation symbols are not available")
        }
        let enabled = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)
        let enable = unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)
        let previous = enabled()
        enable(1)
        addTeardownBlock { enable(previous); dlclose(handle) }
    }
}
