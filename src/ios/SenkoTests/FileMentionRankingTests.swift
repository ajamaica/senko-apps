import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class FileMentionRankingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 10_000_000)

    private func entry(_ path: String, scope: FileMentionEntry.Scope = .shared,
                       age: TimeInterval = 0, directory: Bool = false) -> FileMentionEntry {
        FileMentionEntry(linuxPath: path, scope: scope, mountName: nil,
                         modifiedAt: now.addingTimeInterval(-age), isDirectory: directory)
    }

    private func rank(_ entries: [FileMentionEntry], _ query: String, limit: Int = 100) -> [FileMentionEntry] {
        FileMentionRanking.rank(entries, query: query, limit: limit, now: now)
    }

    func testNameTiersOutrankScopeAndFreshness() {
        let paths = [
            "/var/senko/shared/foo", "/var/senko/shared/foo.txt", "/var/senko/shared/foobar.txt",
            "/var/senko/shared/my-foo.txt", "/var/senko/shared/myfoo.txt", "/var/senko/shared/foo/other.txt",
        ]
        let entries = paths.enumerated().map { offset, path in
            entry(path, scope: offset == 0 ? .memory : .skills, age: offset == 0 ? 10_000_000 : 0)
        }
        XCTAssertEqual(rank(entries.reversed(), "FOO").map(\.linuxPath), paths)
        XCTAssertEqual(rank(entries.reversed(), "foo", limit: 2).map(\.linuxPath), Array(paths.prefix(2)))
    }

    func testWordBoundariesAndCrossComponentQueries() {
        let boundary = entry("/root/x-foo-bar.txt")
        let middle = entry("/root/xfoo-bar.txt")
        XCTAssertEqual(rank([middle, boundary], "foo-bar"), [boundary, middle])
        XCTAssertEqual(rank([boundary], "root/x-"), [boundary])
        XCTAssertEqual(rank([boundary], "zzz"), [])
    }

    func testWhitespaceTrimmingAndEmptyQueryOrdering() {
        let entries = [entry("/z/foo"), entry("/a/foo")]
        XCTAssertEqual(rank(entries, " \n "), entries)
        XCTAssertEqual(rank(entries, " foo "), entries)
        XCTAssertEqual(rank(entries, "foo", limit: 0), [])
    }

    func testScopeRootRecencyAndPathLengthTies() {
        let nested = entry("/var/senko/skills/sub/foo", scope: .skills, directory: true)
        let root = entry("/var/senko/skills/foo", scope: .skills, directory: true)
        XCTAssertEqual(rank([nested, root], "foo"), [root, nested])
        let old = entry("/a/foo", age: 56 * 86_400)
        let fresh = entry("/longer/foo")
        let future = entry("/future/foo", age: -1)
        XCTAssertEqual(rank([old, fresh, future], "foo"), [future, fresh, old])
        XCTAssertEqual(rank([entry("/long/foo"), entry("/a/foo")], "foo"), [entry("/a/foo"), entry("/long/foo")])
        XCTAssertTrue(FileMentionRanking.isScopeRoot(root))
        XCTAssertFalse(FileMentionRanking.isScopeRoot(nested))
        XCTAssertFalse(FileMentionRanking.isScopeRoot(entry(root.linuxPath)))
        XCTAssertFalse(FileMentionRanking.isScopeRoot(entry("/var/senko/skills/", directory: true)))
    }

    func testUnicodeBasenamesAndStableEqualRanks() {
        let first = entry("/a/你好.swift")
        let second = entry("/b/你好.swift")
        XCTAssertEqual(rank([first, second], "你好"), [first, second])
        XCTAssertEqual(rank([second, first], "你好"), [second, first])
    }
}
