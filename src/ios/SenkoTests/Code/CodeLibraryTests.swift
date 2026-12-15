import XCTest
@testable import Senko

/// The Code library's pure rules (Phase 2 Task 4): the flagged Production mode, the clone sheet's suggested name and
/// the failure sentences. Android twin: test code/CodeLibraryTest.kt.
final class CodeLibraryTests: XCTestCase {
    func testProductionOmitsCodeWithFlagOff() {
        XCTAssertEqual(ProductionScreen.modes(code: false), [.videos, .images, .terminal])
        XCTAssertEqual(ProductionScreen.modes(code: true), [.videos, .images, .code, .terminal])
        // A stored "code" from a build with the flag on falls back to Videos when it is off.
        XCTAssertEqual(ProductionScreen.tab(stored: "code", code: false), .videos)
        XCTAssertEqual(ProductionScreen.tab(stored: "code", code: true), .code)
        XCTAssertEqual(ProductionScreen.tab(stored: "images", code: false), .images)
        XCTAssertEqual(ProductionScreen.tab(stored: "unknown", code: true), .videos)
    }

    func testProductionIncludesCodeWithTheShippingAvailability() {
        XCTAssertEqual(ProductionScreen.modes(code: CodeFeature.isEnabled), [.videos, .images, .code, .terminal])
        XCTAssertEqual(ProductionScreen.tab(stored: "code", code: CodeFeature.isEnabled), .code)
    }

    func testCloneNameFromURL() {
        XCTAssertEqual(CodeCloneSheet.suggestedName(for: "https://github.com/ajamaica/senko.git", taken: []), "senko")
        XCTAssertEqual(CodeCloneSheet.suggestedName(for: "https://x.org/a/b/", taken: []), "b")
        XCTAssertEqual(CodeCloneSheet.suggestedName(for: "https://github.com/ajamaica/senko.git", taken: ["senko"]), "senko 2")
        XCTAssertEqual(CodeCloneSheet.suggestedName(for: "https://github.com/ajamaica/senko", taken: ["senko", "senko 2"]),
                       "senko 3")
        // Nothing usable: no suggestion (the person types one).
        XCTAssertEqual(CodeCloneSheet.suggestedName(for: "https://x.org/", taken: []), "")
        XCTAssertEqual(CodeCloneSheet.suggestedName(for: "", taken: []), "")
        // A hidden name is no folder name: its dot goes.
        XCTAssertEqual(CodeCloneSheet.suggestedName(for: "https://x.org/a/.dotfiles.git", taken: []), "dotfiles")
        // Only percent-escapes are decoded: a plus stays a plus.
        XCTAssertEqual(CodeCloneSheet.suggestedName(for: "https://github.com/someone/c++.git", taken: []), "c++")
        XCTAssertEqual(CodeCloneSheet.suggestedName(for: "https://x.org/a/my%20tool.git", taken: []), "my tool")
        XCTAssertEqual(CodeCloneSheet.suggestedName(for: "https://x.org/.git", taken: []), "")
        // The unused-name rule both platforms share.
        XCTAssertEqual(CodeCloneSheet.freeName("", taken: []), "")
        XCTAssertEqual(CodeCloneSheet.freeName("Project", taken: ["Project"]), "Project 2")
    }

    func testCloneFailureMessages() {
        let url = "https://someone:secret@github.com/tidepool-notes/harbor.git"
        let name = CodeCloneSheet.suggestedName(for: url, taken: [])
        XCTAssertEqual(name, "harbor")
        var titles = Set<String>()
        for failure in CodeCloneFailure.allCases {
            let title = failure.title
            let message = failure.message(name: name)
            XCTAssertFalse(title.isEmpty, "\(failure)")
            XCTAssertFalse(message.isEmpty, "\(failure)")
            for text in [title, message] {
                XCTAssertFalse(text.contains(url), "\(failure)")
                XCTAssertFalse(text.contains("github.com"), "\(failure)")
                XCTAssertFalse(text.contains("secret"), "\(failure)")
                XCTAssertFalse(text.contains("someone"), "\(failure)")
            }
            titles.insert(title)
        }
        XCTAssertEqual(titles.count, CodeCloneFailure.allCases.count, "each failure reads differently")
        XCTAssertTrue(CodeCloneFailure.nameTaken.message(name: name).contains(name))
    }

    /// Two opens back to back (a double tap, or taps on two rows) take one hold; closing releases it.
    @MainActor
    func testBackToBackOpensTakeOneHold() async throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeLibraryTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                              appData: base.appendingPathComponent("AppData", isDirectory: true),
                              trash: base.appendingPathComponent("Trash", isDirectory: true))
        let coordinator = CodeCoordinator(store: store)
        let first = try await coordinator.create(name: "first")
        let second = try await coordinator.create(name: "second")
        let opener = CodeProjectOpener(coordinator: coordinator)

        async let a = opener.open(first.id)
        async let b = opener.open(first.id)
        async let c = opener.open(second.id)
        let opened = try await [a, b, c]
        XCTAssertEqual(opened.filter { $0 }.count, 1, "only one open goes through")
        XCTAssertNotNil(opener.held)

        await opener.close()
        XCTAssertNil(opener.held)
        // Every hold the opener took is released: a fresh open of each project is its only holder.
        for id in [first.id, second.id] {
            let (session, _) = try await coordinator.open(id)
            XCTAssertEqual(session.holders, 1, "\(id)")
            try await coordinator.close(id)
            XCTAssertEqual(session.holders, 0, "\(id)")
        }
        await coordinator.closeAll()
    }

    /// The library goes away while an open is in flight: the hold that open takes afterwards is given back.
    @MainActor
    func testAnOpenThatFinishesAfterTheLibraryWentAwayReleasesItsHold() async throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeLibraryTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                              appData: base.appendingPathComponent("AppData", isDirectory: true),
                              trash: base.appendingPathComponent("Trash", isDirectory: true))
        let coordinator = CodeCoordinator(store: store)
        let project = try await coordinator.create(name: "late")
        let gate = AsyncStream<Void>.makeStream()
        let opener = CodeProjectOpener(open: { id in
            for await _ in gate.stream { break }          // held back until the test lets it go
            _ = try await coordinator.open(id)
        }, close: { try await coordinator.close($0) })

        let opening = Task { try await opener.open(project.id) }
        while opener.pending == nil { await Task.yield() }
        opener.viewDisappeared()
        gate.continuation.yield(())
        let opened = try await opening.value

        XCTAssertFalse(opened)
        XCTAssertNil(opener.held)
        XCTAssertNil(opener.pending)
        let (session, _) = try await coordinator.open(project.id)
        XCTAssertEqual(session.holders, 1, "the late open's hold was given back")
        try await coordinator.close(project.id)
        XCTAssertEqual(session.holders, 0)
        await coordinator.closeAll()
    }

    func testEveryCodeFailureHasAMessage() {
        let failures: [CodeFailure] = [.invalidPath, .invalidName, .nameTaken, .stale, .diskChanged, .notOpen, .readOnly,
                                       .binary, .limit, .storage("rename failed"), .bookmarkStale]
            + CodeCloneFailure.allCases.map { .clone($0) }
        for failure in failures {
            XCTAssertFalse(failure.message.isEmpty, "\(failure)")
            XCTAssertEqual(failure.errorDescription, failure.message)
        }
        // A storage detail is for the log, never the sentence.
        XCTAssertFalse(CodeFailure.storage("rename failed").message.contains("rename failed"))
    }
}
