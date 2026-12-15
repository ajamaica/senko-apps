import UIKit
import XCTest
@testable import Senko

/// iOS can rebuild the chat while Senko is in the background. The new list's
/// layout passes are skipped there (watchdog guard) and UIKit counts them as
/// done, so the transcript stayed empty on return until a touch forced a pass.
@MainActor
final class MessageListForegroundReturnTests: XCTestCase {
    private final class Rows: NSObject, UICollectionViewDataSource {
        var count = 0
        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { count }
        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            collectionView.dequeueReusableCell(withReuseIdentifier: "row", for: indexPath)
        }
    }

    private static let realAppState = NoAnimationCollectionView.isBackgrounded
    private var window: UIWindow!
    private var list: NoAnimationCollectionView!
    private let rows = Rows()

    override func setUp() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
    }

    override func tearDown() async throws {
        NoAnimationCollectionView.isBackgrounded = Self.realAppState
        window.isHidden = true
        window = nil
        list = nil
    }

    /// A list made and filled while `backgrounded` says so, as the rebuilt chat is.
    private func makeFilledList(backgrounded: Bool) {
        NoAnimationCollectionView.isBackgrounded = { backgrounded }
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: 390, height: 80)
        layout.minimumLineSpacing = 0
        list = NoAnimationCollectionView(frame: window.bounds, collectionViewLayout: layout)
        list.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "row")
        list.dataSource = rows
        window.rootViewController?.view.addSubview(list)
        list.layoutIfNeeded()
        rows.count = 20
        list.reloadData()
        list.layoutIfNeeded()
    }

    func testListFilledInBackgroundIsLaidOutOnReturn() {
        makeFilledList(backgrounded: true)
        XCTAssertEqual(list.contentSize.height, 0, "precondition: no pass ran while backgrounded")
        XCTAssertTrue(list.visibleCells.isEmpty, "precondition: nothing on screen while backgrounded")

        NoAnimationCollectionView.isBackgrounded = { false }
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)

        XCTAssertEqual(list.contentSize.height, 20 * 80, accuracy: 1, "the rows are laid out without a touch")
        XCTAssertFalse(list.visibleCells.isEmpty, "rows are on screen without a touch")
    }

    func testStillBackgroundedNotificationWaits() {
        makeFilledList(backgrounded: true)
        // willEnterForeground can arrive before the app leaves the background.
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        XCTAssertEqual(list.contentSize.height, 0, "no layout while still backgrounded")

        NoAnimationCollectionView.isBackgrounded = { false }
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(list.contentSize.height, 20 * 80, accuracy: 1)
    }

    func testForegroundListIsNotReloadedOnReturn() {
        makeFilledList(backgrounded: false)
        XCTAssertEqual(list.contentSize.height, 20 * 80, accuracy: 1)
        let cell = list.cellForItem(at: IndexPath(item: 0, section: 0))
        XCTAssertNotNil(cell)
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertTrue(list.cellForItem(at: IndexPath(item: 0, section: 0)) === cell, "nothing was skipped, so no reload")
    }
}
