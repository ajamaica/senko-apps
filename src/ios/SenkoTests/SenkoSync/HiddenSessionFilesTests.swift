import Foundation
import XCTest
@testable import Senko

/// The live change tracker skips hidden (dot-named) paths, as the full scan and
/// export do, so a state file a guest program keeps in the chat's folders (the
/// connected-services daemon's `offloads/.senko-mcp/daemon-*.json`) is never
/// uploaded and deleted through iCloud.
final class HiddenSessionFilesTests: XCTestCase {
    private let base = URL(fileURLWithPath: "/private/var/x/SenkoChat/senko")

    func testTheRouterSkipsHiddenPaths() {
        let changes = [
            RuntimeMountObserver.Change(path: base.path + "/sess-1/offloads/.senko-mcp/daemon-a.json", deleted: false),
            RuntimeMountObserver.Change(path: base.path + "/sess-1/offloads/.senko-mcp/daemon-a.json", deleted: true),
            RuntimeMountObserver.Change(path: base.path + "/sess-1/workspace/.git/config", deleted: false),
            RuntimeMountObserver.Change(path: base.path + "/sess-1/workspace/.env", deleted: false),
            RuntimeMountObserver.Change(path: base.path + "/sess-1/workspace/site/index.html", deleted: false),
            RuntimeMountObserver.Change(path: base.path + "/sess-1/offloads/report.csv", deleted: true),
        ]
        let routed = SessionMountChangeRouter.route(changes, resolvedBase: base, observedAtNs: 3)
        XCTAssertEqual(routed.sessionChanges.map(\.rawPath), [base.path + "/sess-1/workspace/site/index.html",
                                                             base.path + "/sess-1/offloads/report.csv"])
    }

    func testTheGuestFormIsSkippedToo() {
        func r(_ path: String) -> String? {
            SessionFileChangeTracker.resolveSessionRelative(rawPath: path, sessionId: "sess-1", senkoBaseURL: base)
        }
        XCTAssertNil(r("/var/senko/offloads/.senko-mcp/daemon-a.json"))
        XCTAssertNil(r("/var/senko/workspace/.hidden"))
        XCTAssertEqual(r("/var/senko/workspace/a.b/c.txt"), "workspace/a.b/c.txt", "a dot inside a name is not hidden")
    }

    func testTheRuleMatchesTheFullScans() {
        XCTAssertTrue(SessionFileScan.isHidden("offloads/.senko-mcp/daemon-a.json"))
        XCTAssertTrue(SessionFileScan.isHidden(".x"))
        XCTAssertFalse(SessionFileScan.isHidden("workspace/notes.v2.md"))
    }
}
