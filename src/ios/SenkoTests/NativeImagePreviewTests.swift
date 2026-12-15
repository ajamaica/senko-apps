import Photos
import XCTest
@testable import Senko

@MainActor final class NativeImagePreviewTests: XCTestCase {
    private func image(_ size: CGSize = CGSize(width: 200, height: 100), _ color: UIColor = .red) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            color.setFill(); context.fill(CGRect(origin: .zero, size: size))
        }
    }
    func testNativeViewportFitsCentersAndReplacesTheImage() {
        let view = NativeImageViewport(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        let first = image(), second = image(CGSize(width: 100, height: 200), .blue)
        view.configure(image: first, maximum: 3, verticalOnly: true, dismiss: {}, tap: nil)
        view.layoutIfNeeded()
        XCTAssertEqual(view.picture.frame.size, CGSize(width: 300, height: 150))
        XCTAssertEqual(view.scroll.contentInset.top, 225)
        view.scroll.setZoomScale(2, animated: false)
        XCTAssertEqual(view.scroll.zoomScale, 2)
        view.configure(image: second, maximum: 3, verticalOnly: true, dismiss: {}, tap: nil)
        view.layoutIfNeeded()
        XCTAssertTrue(view.picture.image === second)
        XCTAssertEqual(view.scroll.zoomScale, 1)
        XCTAssertEqual(view.picture.frame.size, CGSize(width: 300, height: 600))
    }
    func testResizingRefitsAndInvalidZoomLimitsCannotBreakTheScrollView() {
        let view = NativeImageViewport(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        let photo = image()
        view.configure(image: photo, maximum: .nan, verticalOnly: false, dismiss: {}, tap: nil)
        view.layoutIfNeeded(); view.scroll.setZoomScale(3, animated: false)
        view.frame.size = CGSize(width: 600, height: 300); view.layoutIfNeeded()
        XCTAssertEqual(view.scroll.zoomScale, 1)
        XCTAssertEqual(view.picture.frame.size, CGSize(width: 600, height: 300))
        view.configure(image: photo, maximum: -1, verticalOnly: false, dismiss: {}, tap: nil)
        XCTAssertEqual(view.scroll.maximumZoomScale, 1)
    }
    func testGalleryLeavesHorizontalSwipesAndZoomedPansToNativeScrollers() {
        XCTAssertFalse(NativeImageViewport.acceptsPull(zoom: 1, direction: CGPoint(x: 200, y: 5), verticalOnly: true))
        XCTAssertTrue(NativeImageViewport.acceptsPull(zoom: 1, direction: CGPoint(x: 5, y: 200), verticalOnly: true))
        XCTAssertFalse(NativeImageViewport.acceptsPull(zoom: 2, direction: CGPoint(x: 0, y: 200), verticalOnly: false))
    }
    func testCancelledPullRestoresTheCanvasWithoutDismissing() {
        let view = NativeImageViewport(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        var dismissed = 0
        view.configure(image: image(), maximum: 3, verticalOnly: false,
                       dismiss: { dismissed += 1 }, tap: nil)
        view.layoutIfNeeded()
        let distance = CGPoint(x: 20, y: 120)
        view.updatePull(.changed, translation: distance)
        XCTAssertEqual(view.scroll.transform.ty, 120)
        view.updatePull(.cancelled, translation: distance)
        XCTAssertEqual(dismissed, 0)
        XCTAssertEqual(view.scroll.transform, .identity)
        view.updatePull(.ended, translation: distance)
        XCTAssertEqual(dismissed, 1)
    }
    func testPNGShareLifecycleAndWriteFailure() async throws {
        let actions = ImagePreviewActions()
        await actions.share(image())
        let first = try XCTUnwrap(actions.shareURL)
        XCTAssertNotNil(UIImage(contentsOfFile: first.path))
        await actions.share(image(CGSize(width: 40, height: 60), .blue))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        let second = try XCTUnwrap(actions.shareURL)
        actions.clearShare()
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        await actions.share(image(), directory: first.appendingPathComponent("missing"))
        XCTAssertNil(actions.shareURL); XCTAssertTrue(actions.shareFailed)
    }
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("image-share-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func pngs(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    }
    /// Holds the first PNG write until opened; later writes pass straight through.
    private actor FirstWriteGate {
        private var calls = 0
        private var arrived = false
        private var waiter: CheckedContinuation<Void, Never>?
        private var opened = false
        func pass() async {
            calls += 1
            guard calls == 1, !opened else { return }
            arrived = true
            await withCheckedContinuation { waiter = $0 }
        }
        func untilArrived() async { while !arrived { await Task.yield() } }
        func open() {
            opened = true
            waiter?.resume()
            waiter = nil
        }
    }
    private func gated(_ gate: FirstWriteGate) -> ImagePreviewActions {
        ImagePreviewActions(writer: { image, directory in
            await gate.pass()
            return ImagePreviewActions.writePNG(image, in: directory)
        })
    }
    func testAShareOvertakenByClearRemovesItsFileAndPublishesNothing() async throws {
        let gate = FirstWriteGate()
        let actions = gated(gate), directory = try folder()
        let share = Task { await actions.share(image(), directory: directory) }
        await gate.untilArrived()
        actions.clearShare()
        await gate.open()
        await share.value
        XCTAssertNil(actions.shareURL)
        XCTAssertFalse(actions.shareFailed)
        XCTAssertEqual(try pngs(in: directory), [])
    }
    func testOnlyTheNewestShareKeepsItsFile() async throws {
        let gate = FirstWriteGate()
        let actions = gated(gate), directory = try folder()
        let older = Task { await actions.share(image(), directory: directory) }
        await gate.untilArrived()
        await actions.share(image(CGSize(width: 10, height: 10), .blue), directory: directory)
        XCTAssertNotNil(actions.shareURL)
        await gate.open()
        await older.value
        let kept = try XCTUnwrap(actions.shareURL)
        XCTAssertEqual(try pngs(in: directory).map(\.lastPathComponent), [kept.lastPathComponent])
    }
    func testAnOvertakenShareCannotRaiseAFailure() async throws {
        let gate = FirstWriteGate()
        let actions = gated(gate), directory = try folder()
        let missing = directory.appendingPathComponent("missing")
        let failing = Task { await actions.share(image(), directory: missing) }
        await gate.untilArrived()
        await actions.share(image(CGSize(width: 10, height: 10)), directory: directory)
        await gate.open()
        await failing.value
        XCTAssertFalse(actions.shareFailed)
        XCTAssertNotNil(actions.shareURL)
    }
    func testCancelledShareRemovesItsFile() async throws {
        let actions = ImagePreviewActions(), directory = try folder()
        let share = Task { await actions.share(image(CGSize(width: 1200, height: 1200)), directory: directory) }
        share.cancel()
        await share.value
        XCTAssertNil(actions.shareURL)
        XCTAssertEqual(try pngs(in: directory), [])
    }
    func testShareDeletesThePreviousFileBeforeTheNewOneIsReady() async throws {
        let actions = ImagePreviewActions(), directory = try folder()
        await actions.share(image(), directory: directory)
        let first = try XCTUnwrap(actions.shareURL)
        let next = Task { await actions.share(image(CGSize(width: 1200, height: 1200)), directory: directory) }
        await Task.yield()
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertNil(actions.shareURL)
        await next.value
        XCTAssertNotNil(actions.shareURL)
    }
    func testSaveStateSymbols() {
        let states: [ImagePreviewActions.SaveState] = [.ready, .saving, .saved, .failed, .denied]
        XCTAssertEqual(states.map(\.symbol), ["square.and.arrow.down", "hourglass", "checkmark", "exclamationmark.triangle", "lock"])
    }
    func testZoomValueStaysSpeakableAtAnExtremeLimit() {
        let view = NativeImageViewport(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        view.configure(image: image(), maximum: .greatestFiniteMagnitude, verticalOnly: false, dismiss: {}, tap: nil)
        view.layoutIfNeeded()
        XCTAssertEqual(view.picture.accessibilityValue, 1.0.formatted(.percent.precision(.fractionLength(0))))
    }
    func testCopyPublishesRealImageDataToThePasteboard() throws {
        let board = try XCTUnwrap(UIPasteboard.withUniqueName())
        defer { UIPasteboard.remove(withName: board.name) }
        let actions = ImagePreviewActions()
        actions.copy(image(), to: board)
        XCTAssertNotNil(board.image)
        XCTAssertTrue(actions.copied)
    }
    func testDeniedPhotoAccessExplainsAndOffersSettings() async {
        let actions = ImagePreviewActions(), photo = image()
        var writes = 0
        for status in [PHAuthorizationStatus.denied, .restricted] {
            await actions.save(photo, authorize: { status }, write: { _ in writes += 1 })
            XCTAssertEqual(actions.saveState, .denied); XCTAssertEqual(writes, 0)
            XCTAssertTrue(actions.asksForPhotosAccess)
            var opened: URL?
            actions.openPhotosSettings(open: { opened = $0 })
            XCTAssertEqual(opened?.absoluteString, UIApplication.openSettingsURLString)
            XCTAssertFalse(actions.asksForPhotosAccess)
        }
        // Access granted in Settings: the next tap saves.
        await actions.save(photo, authorize: { .authorized }, write: { _ in writes += 1 })
        XCTAssertEqual(actions.saveState, .saved); XCTAssertEqual(writes, 1)
        actions.resetSaveFeedback(); XCTAssertEqual(actions.saveState, .ready)
    }
    func testPhotoWriteFailureAndDuplicateInFlightSave() async {
        let actions = ImagePreviewActions(), photo = image()
        await actions.save(photo, authorize: { .limited }, write: { _ in throw CocoaError(.fileWriteUnknown) })
        XCTAssertEqual(actions.saveState, .failed)
        await actions.save(photo, authorize: {
            await actions.save(photo, authorize: { XCTFail("duplicate authorization"); return .authorized },
                               write: { _ in XCTFail("duplicate write") })
            return .authorized
        }, write: { _ in })
        XCTAssertEqual(actions.saveState, .saved)
    }
}
