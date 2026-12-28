import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Panels a finger drags: where they rest, how they resist past their ends, and that one caught while it settles
/// carries on from where it is drawn.
@MainActor
final class DraggedPanelTests: XCTestCase {
    private let host = ChatScreenHost()

    override func setUp() async throws { try await host.waitForScene() }

    override func tearDown() async throws { host.tearDown() }

    // MARK: The History lip's release

    func testTheLipRestsWhereItIsHeading() {
        func opens(_ progress: CGFloat, _ translation: CGFloat, _ velocity: CGFloat) -> Bool {
            HistoryLipRelease.rest(progress: progress, translation: translation, velocity: velocity, travel: 600)
        }
        // Closed.
        XCTAssertFalse(opens(0, 0, 0))
        XCTAssertFalse(opens(0, -299, 0))
        XCTAssertFalse(opens(0, -300, 0), "exactly half way stays closed")
        XCTAssertTrue(opens(0, -301, 0))
        XCTAssertTrue(opens(0, -20, -1500), "a flick up opens")
        XCTAssertFalse(opens(0, -20, -1400))
        XCTAssertFalse(opens(0, -400, 600), "dragged up, flicked back down")
        XCTAssertFalse(opens(0, 80, 0))
        // Open.
        XCTAssertTrue(opens(1, 0, 0))
        XCTAssertTrue(opens(1, 299, 0))
        XCTAssertFalse(opens(1, 300, 0), "exactly half way closes")
        XCTAssertFalse(opens(1, 20, 1400))
        XCTAssertTrue(opens(1, 20, 1300))
        XCTAssertTrue(opens(1, 400, -600))
        XCTAssertTrue(opens(1, -80, 0))
    }

    /// The lip opens when, carried on for 0.2 s at its release speed, it would be nearer to open than to closed.
    func testTheLipKeepsItsReleaseRule() {
        for travel in [CGFloat(1), 480, 600, 713] {
            for progress in [CGFloat(0), 1] {
                for translation in stride(from: CGFloat(-800), through: 800, by: 25) {
                    for velocity in stride(from: CGFloat(-4000), through: 4000, by: 125) {
                        let projected = (1 - progress) * travel + translation + velocity * 0.2
                        XCTAssertEqual(HistoryLipRelease.rest(progress: progress, translation: translation,
                                                              velocity: velocity, travel: travel),
                                       projected < travel * 0.5, "\(travel) \(progress) \(translation) \(velocity)")
                    }
                }
            }
        }
    }

    /// A drag the system takes over is released with no travel and no speed.
    func testACancelledDragLeavesTheLipWhereItWas() {
        for travel in [CGFloat(1), 480, 713] {
            XCTAssertFalse(HistoryLipRelease.rest(progress: 0, translation: 0, velocity: 0, travel: travel))
            XCTAssertTrue(HistoryLipRelease.rest(progress: 1, translation: 0, velocity: 0, travel: travel))
        }
    }

    // MARK: Past the ends

    func testTheLipResistsAboveOpenOnlyAsFarAsItsFootReaches() {
        func offset(_ position: CGFloat, topGap: CGFloat) -> CGFloat {
            HistoryLipRelease.offset(position, travel: 600, topGap: topGap)
        }
        XCTAssertEqual(offset(250, topGap: 60), 250)
        XCTAssertEqual(offset(-100, topGap: 60), -30, accuracy: 1e-9)
        XCTAssertEqual(offset(-1000, topGap: 60), -60, "the foot stays on the screen's edge")
        XCTAssertEqual(offset(-100, topGap: 0), 0, "nothing below the foot to show")
        XCTAssertEqual(offset(700, topGap: 60), 600, "the closed lip never sinks")
    }

    func testTheEditorPanelResistsPastItsShortestAndTallest() {
        func height(_ lifted: CGFloat, room: CGFloat = 750, most: CGFloat = 800) -> CGFloat {
            EditorChatSheetMetrics.draggedHeight(lifted, collapsedHeight: 120, room: room, most: most)
        }
        XCTAssertEqual(height(400), 400)
        XCTAssertEqual(height(850), 780, accuracy: 1e-9)
        XCTAssertEqual(height(20), 90, accuracy: 1e-9)
        XCTAssertEqual(height(-2000), 0, "never a negative height")
        XCTAssertEqual(height(100, room: 80), 86, accuracy: 1e-9, "a room shorter than collapsed")
    }

    func testTheEditorPanelNeverGrowsPastItsContainer() {
        func height(_ lifted: CGFloat, room: CGFloat, most: CGFloat) -> CGFloat {
            EditorChatSheetMetrics.draggedHeight(lifted, collapsedHeight: 120, room: room, most: most)
        }
        XCTAssertEqual(height(2000, room: 750, most: 800), 800, "into the top inset and no further")
        XCTAssertEqual(height(900, room: 800, most: 800), 800, "no inset: it stays under the bar above it")
        XCTAssertEqual(height(900, room: 0, most: -10), 0, "a keyboard taller than the container")
    }

    func testAResistedPositionGoesBackToTheFinger() {
        for position in [CGFloat(-90), 0, 120, 300, 420] {
            XCTAssertEqual(SenkoSettle.unresisted(SenkoSettle.resisted(position, in: 0...300), in: 0...300), position, accuracy: 1e-9)
        }
    }

    func testAVideoFollowsAPullDownAndResistsAPushUp() {
        XCTAssertEqual(SenkoSettle.resisted(140, in: 0 ... .infinity), 140)
        XCTAssertEqual(SenkoSettle.resisted(-50, in: 0 ... .infinity), -15, accuracy: 1e-9)
    }

    // MARK: Caught while settling

    @MainActor private final class Panel: ObservableObject {
        @Published var position: CGFloat = 600
        let catching = SenkoPanelCatch()
        var frames: [CGFloat] = []
        /// What a gesture state would say: true from the drag's first event until it ends or is cancelled.
        @Published var isDragging = false
        func drag(_ translation: CGFloat) {
            isDragging = true
            catching.follow(translation, rest: 0, in: 0...600) { position = $0 }
        }
        /// The system takes the drag over: the gesture state resets and no end is reported.
        func cancel() { isDragging = false }
        /// The finger lifts: where the panel is, for the release.
        func end(_ translation: CGFloat) -> CGFloat {
            isDragging = false
            return catching.end() + translation
        }
    }

    private struct PanelView: View {
        @ObservedObject var panel: Panel
        var body: some View {
            Color.red.senkoPanel(at: SenkoSettle.resisted(panel.position, in: 0...600), catching: panel.catching) { view, y in
                let _ = panel.frames.append(y)
                view.offset(y: y)
            }
            .senkoDragCancelled(isDragging: panel.isDragging, catching: panel.catching) {
                withAnimation(SenkoMotion.settle) { panel.position = 0 }
            }
        }
    }

    private func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func hostedPanel() -> Panel {
        let panel = Panel()
        _ = host.host(PanelView(panel: panel))
        return panel
    }

    /// Runs `animation` from `start` to 0 and stops while it is still on its way.
    private func moving(_ panel: Panel, from start: CGFloat = 600, _ animation: Animation) throws -> CGFloat {
        panel.position = start
        wait(0.1)
        withAnimation(animation) { panel.position = 0 }
        let far = abs(SenkoSettle.resisted(start, in: 0...600))
        let mid = 0.1 * far...0.9 * far
        for _ in 0..<60 where !mid.contains(abs(panel.frames.last ?? 0)) { wait(0.01) }
        let last = try XCTUnwrap(panel.frames.last)
        XCTAssertTrue(mid.contains(abs(last)), "caught on its way: \(last)")
        panel.frames = []
        return last
    }

    func testAPanelCaughtWhileItSettlesStaysUnderTheFinger() throws {
        for animation in [SenkoMotion.settle, .senko(.standard)] {
            let panel = hostedPanel()
            let caught = try moving(panel, animation)
            panel.drag(0)
            wait(0.1)
            XCTAssertFalse(panel.frames.isEmpty)
            for frame in panel.frames { XCTAssertEqual(frame, caught, accuracy: 1, "\(panel.frames)") }
            panel.drag(40)
            wait(0.1)
            XCTAssertEqual(try XCTUnwrap(panel.frames.last), caught + 40, accuracy: 1)
            XCTAssertEqual(panel.catching.end(), caught, accuracy: 1)

            // Let go again: it settles from the finger, without passing its stop.
            panel.frames = []
            withAnimation(SenkoMotion.settle) { panel.position = 0 }
            wait(0.8)
            XCTAssertTrue(panel.frames.contains { $0 > 0.2 * caught && $0 < 0.9 * caught }, "\(panel.frames)")
            XCTAssertGreaterThan(try XCTUnwrap(panel.frames.min()), -0.01 * 600)
            XCTAssertEqual(try XCTUnwrap(panel.frames.last), 0, accuracy: 0.5)
        }
    }

    /// Caught on its way back from past an end, where a point of finger travel is less than a point of panel.
    func testAPanelCaughtPastItsEndStaysUnderTheFinger() throws {
        let panel = hostedPanel()
        let caught = try moving(panel, from: -300, SenkoMotion.settle)
        panel.drag(0)
        wait(0.1)
        XCTAssertFalse(panel.frames.isEmpty)
        for frame in panel.frames { XCTAssertEqual(frame, caught, accuracy: 1, "\(panel.frames)") }
    }

    /// A gesture reports its first change only after the finger has moved: that travel is not the panel's.
    func testTheFirstEventOfACatchDoesNotStepThePanel() throws {
        for first in [CGFloat(8), -8, 60] {
            let panel = hostedPanel()
            let caught = try moving(panel, SenkoMotion.settle)
            panel.drag(first)
            wait(0.1)
            XCTAssertFalse(panel.frames.isEmpty)
            for frame in panel.frames { XCTAssertEqual(frame, caught, accuracy: 1, "first event \(first)") }
            panel.drag(first + 30)
            wait(0.1)
            XCTAssertEqual(try XCTUnwrap(panel.frames.last), caught + 30, accuracy: 1)
            XCTAssertEqual(panel.end(first + 30), caught + 30, accuracy: 1, "released from where it is drawn")
        }
    }

    func testACancelledDragSettlesAndIsForgotten() throws {
        let panel = hostedPanel()
        _ = try moving(panel, SenkoMotion.settle)
        panel.drag(8)
        panel.drag(200)
        wait(0.1)
        panel.cancel()
        wait(0.8)
        XCTAssertEqual(try XCTUnwrap(panel.frames.last), 0, accuracy: 0.5, "back at its stop")
        panel.drag(25)
        wait(0.1)
        XCTAssertEqual(try XCTUnwrap(panel.frames.last), 25, accuracy: 0.5)
        XCTAssertEqual(panel.end(25), 25, accuracy: 0.5)
    }

    /// Caught again before the cancelled drag's settle is over; the sheet's release reads its height from the result.
    func testADragAfterACancelledOneStartsWhereThePanelIsDrawn() throws {
        let panel = hostedPanel()
        _ = try moving(panel, SenkoMotion.settle)
        panel.drag(8)
        panel.drag(300)
        wait(0.1)
        panel.cancel()
        wait(0.1)
        let drawn = try XCTUnwrap(panel.frames.last)
        panel.frames = []
        panel.drag(8)
        wait(0.1)
        for frame in panel.frames { XCTAssertEqual(frame, drawn, accuracy: 1, "\(panel.frames)") }
        XCTAssertFalse(panel.frames.isEmpty)
        func detent(_ height: CGFloat) -> EditorChatDetent {
            EditorChatSheetMetrics.snap(offsetHeight: height, velocity: 0, container: 800, topInset: 50, collapsedHeight: 0)
        }
        XCTAssertEqual(detent(panel.end(8)), detent(drawn))
    }

    /// A release that was reported is not mistaken for a cancelled drag.
    func testAReportedReleaseKeepsItsOwnStop() {
        let panel = hostedPanel()
        panel.position = 0
        wait(0.1)
        panel.drag(500)
        wait(0.1)
        _ = panel.end(500)
        withAnimation(SenkoMotion.settle) { panel.position = 600 }
        wait(0.8)
        XCTAssertEqual(panel.position, 600)
    }

    func testADragFromRestFollowsTheFingerExactly() {
        let panel = hostedPanel()
        panel.position = 0
        wait(0.1)
        panel.drag(25)
        XCTAssertEqual(panel.position, 25)
        wait(0.1)
        XCTAssertEqual(panel.frames.last, 25)
        XCTAssertEqual(panel.catching.end(), 0)
    }

    // MARK: Dismiss gestures

    func testTheImageComesBackByAnimationAfterAPullThatDoesNotDismiss() throws {
        let window = host.host(Color.clear)
        let view = NativeImageViewport(frame: window.bounds)
        window.addSubview(view)
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in }
        view.configure(image: picture, maximum: 3, verticalOnly: false, dismiss: { XCTFail("dismissed") }, tap: nil)
        view.updatePull(.changed, translation: CGPoint(x: 0, y: 70))
        wait(0.1)
        view.updatePull(.ended, translation: CGPoint(x: 0, y: 70))
        XCTAssertEqual(view.scroll.transform, .identity)
        var drawn: [CGFloat] = []
        for _ in 0..<60 {
            wait(0.01)
            drawn.append(view.scroll.layer.presentation()?.transform.m42 ?? 0)
        }
        XCTAssertTrue(drawn.contains { $0 > 1 && $0 < 69 }, "\(drawn)")
        XCTAssertEqual(try XCTUnwrap(drawn.last), 0, accuracy: 0.5)
        XCTAssertGreaterThan(try XCTUnwrap(drawn.min()), -1, "it does not pass its place")
    }
}
