import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The composer's send button turning into stop: what is drawn may still be moving, what a tap does may not.
@MainActor
final class ComposerSendButtonMotionTests: XCTestCase {
    private final class Model: ObservableObject {
        @Published var state: ComposerSendButton.State
        var sends = 0
        var stops = 0
        init(_ state: ComposerSendButton.State) { self.state = state }
    }

    private struct Probe: View {
        @ObservedObject var model: Model
        var body: some View {
            ComposerSendButton(state: model.state, sendID: "send", stopID: "stop",
                               onSend: { model.sends += 1 }, onStop: { model.stops += 1 })
        }
    }

    private let size = CGSize(width: 64, height: 64)

    private func spin(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    /// In a window of the app's scene, where animations run to their end.
    private func host<V: View>(_ view: V) throws -> UIViewController {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        addTeardownBlock { @MainActor in window.isHidden = true }
        let controller = UIHostingController(rootView: view.ignoresSafeArea())
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        spin(0.5)
        return controller
    }

    private func shot(_ controller: UIViewController) -> Data {
        UIGraphicsImageRenderer(size: size).pngData { _ in
            controller.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
    }

    private func resting(_ state: ComposerSendButton.State) throws -> Data {
        shot(try host(Probe(model: Model(state))))
    }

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

    /// The button's one accessibility element.
    private func button(in view: UIView) -> NSObject? {
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: NSObject) -> NSObject? {
            guard seen.insert(ObjectIdentifier(object)).inserted else { return nil }
            if object.isAccessibilityElement, object.accessibilityTraits.contains(.button) { return object }
            var children: [Any] = (object as? UIView)?.subviews ?? []
            children += object.accessibilityElements ?? []
            let count = object.accessibilityElementCount()
            if count != NSNotFound {
                children += (0..<count).compactMap { object.accessibilityElement(at: $0) }
            }
            for case let child as NSObject in children {
                if let found = walk(child) { return found }
            }
            return nil
        }
        return walk(view)
    }

    private func identifier(_ element: NSObject) -> String? {
        element.responds(to: Selector(("accessibilityIdentifier")))
            ? element.value(forKey: "accessibilityIdentifier") as? String : nil
    }

    func testStopGlyphIsShownOnlyWhileStopping() throws {
        var swaps = false
        _ = try host(Probe(model: Model(.stop)).onPreferenceChange(SenkoGlyphSwapKey.self) { swaps = $0 })
        XCTAssertTrue(swaps, "one glyph takes the other's place")

        let states: [ComposerSendButton.State] = [.send(enabled: true), .stop, .enqueue, .stop, .send(enabled: false)]
        let model = Model(states[0])
        let controller = try host(Probe(model: model))
        var shots: [Data] = []
        for state in states {
            model.state = state
            spin(0.5)
            shots.append(shot(controller))
            XCTAssertEqual(shots.last, try resting(state), "\(state)")
        }
        // Two blank captures would compare equal too.
        XCTAssertNotEqual(shots[0], shots[1])
    }

    func testStateChangedTwiceEndsOnTheLastGlyph() throws {
        for (first, second) in [(ComposerSendButton.State.send(enabled: true), ComposerSendButton.State.stop),
                                (.stop, .send(enabled: true))] {
            let model = Model(first)
            let controller = try host(Probe(model: model))
            model.state = second
            spin(SenkoMotion.standard / 2)
            model.state = first
            spin(0.5)
            XCTAssertEqual(shot(controller), try resting(first), "\(first) after \(second)")
        }
    }

    /// The label and the action are the new state's while the glyph is still turning.
    func testAccessibilityFollowsTheStateAtOnce() throws {
        try exposeAccessibility()
        let model = Model(.send(enabled: true))
        let controller = try host(Probe(model: model))
        func expect(_ label: String, _ id: String, line: UInt = #line) throws -> NSObject {
            let element = try XCTUnwrap(button(in: controller.view), line: line)
            XCTAssertEqual(element.accessibilityLabel, label, line: line)
            XCTAssertEqual(identifier(element), id, line: line)
            return element
        }
        /// One turn of the run loop, far shorter than the glyph's animation.
        func change(to state: ComposerSendButton.State) {
            model.state = state
            spin(0.001)
        }
        _ = try expect(AppLocalized("Send"), "send")

        change(to: .stop)
        _ = try expect(AppLocalized("Stop generating"), "stop").accessibilityActivate()
        XCTAssertEqual([model.sends, model.stops], [0, 1])

        change(to: .send(enabled: true))
        _ = try expect(AppLocalized("Send"), "send").accessibilityActivate()
        XCTAssertEqual([model.sends, model.stops], [1, 1])
    }
}
