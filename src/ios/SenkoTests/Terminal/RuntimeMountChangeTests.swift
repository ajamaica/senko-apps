import XCTest
@testable import Senko

final class RuntimeMountChangeTests: XCTestCase {
    private typealias Change = RustRuntimeSession.MountChange

    func testAChangeBelongsToTheDeepestWritableMountThatHoldsIt() {
        let mounts = [
            RustRuntimeSession.Mount(source: URL(fileURLWithPath: "/host/chat"), target: "/var/senko", readOnly: false),
            RustRuntimeSession.Mount(source: URL(fileURLWithPath: "/host/work"), target: "/var/senko/workspace", readOnly: false),
            RustRuntimeSession.Mount(source: URL(fileURLWithPath: "/host/skills"), target: "/var/senko/skills"),
        ]
        let changes = [
            Change(path: "/var/senko/workspace/site/index.html", deleted: false, file: true),
            Change(path: "/var/senko/notes.md", deleted: true, file: true),
            Change(path: "/var/senko/skills/k/SKILL.md", deleted: false, file: true),
            Change(path: "/var/senko/workspace-old/a.txt", deleted: false, file: true),
            Change(path: "/tmp/scratch", deleted: false, file: true),
            Change(path: "/var/senko/workspace", deleted: false, file: false),
        ]

        XCTAssertEqual(RuntimeMountChange.hostChanges(changes, mounts: mounts), [
            RuntimeMountChange(path: "/host/chat/notes.md", deleted: true),
            RuntimeMountChange(path: "/host/chat/workspace", deleted: false),
            RuntimeMountChange(path: "/host/chat/workspace-old/a.txt", deleted: false),
            RuntimeMountChange(path: "/host/work/site/index.html", deleted: false),
        ])
    }

    func testTheLastWordOnAPathDecidesWhatACommandLeft() {
        let result = RustCommandExecutor.Result(id: 2, exitCode: 0, output: "", errorOutput: "", duration: 0, changes: [
            Change(path: "/w/kept.txt", deleted: false, file: true),
            Change(path: "/w/gone.txt", deleted: false, file: true),
            Change(path: "/w/folder", deleted: false, file: false),
            Change(path: "/w/back.txt", deleted: true, file: true),
            Change(path: "/w/gone.txt", deleted: true, file: true),
            Change(path: "/w/back.txt", deleted: false, file: true),
            Change(path: "/w/kept.txt", deleted: false, file: true),
        ])

        XCTAssertEqual(result.changedFiles, ["/w/back.txt", "/w/kept.txt"])
    }
}
