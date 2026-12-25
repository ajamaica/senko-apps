import XCTest
@testable import Senko

/// What the fake consent sheet saw and how it answers.
private final class ConsentScript: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [PublishConsentRequest] = []
    private let answer: PublishConsentAnswer?

    /// `answer` nil is a run that must not ask at all.
    init(_ answer: PublishConsentAnswer?) { self.answer = answer }

    var asked: [PublishConsentRequest] { lock.withLock { seen } }

    func ask(_ request: PublishConsentRequest) -> PublishConsentAnswer {
        lock.withLock { seen.append(request) }
        return answer ?? .cancelled
    }
}

@MainActor
final class PublishToolTests: XCTestCase {
    private typealias Step = PublishScriptedServer.Step
    private let id = "11111111-1111-1111-1111-111111111111"
    private let url = "https://trip-planner-abc234.apps.example"
    private let trip = "/var/senko/workspace/trip"

    private func environment(chat: String = "chat-1", files: PublishTestFiles, server: PublishScriptedServer,
                             links: PublishedAppLinks, attended: Bool = true, cwd: String = "/",
                             ask: @escaping @Sendable (PublishConsentRequest) async -> PublishConsentAnswer) -> PublishTool.Environment {
        PublishTool.Environment(
            chat: chat,
            cwd: cwd,
            root: { files.root($0) },
            pack: { try PublishPacker.pack(directory: $0, fallbackName: $1) },
            backend: server.backend,
            attended: { attended },
            ask: ask,
            links: links)
    }

    private func app(_ id: String, _ name: String, updated: String = "2026-11-23T10:00:00+00:00") -> [String: Any] {
        ["id": id, "name": name, "url": "https://\(id.prefix(4)).apps.example", "status": "active",
         "paused_reason": NSNull(), "updated_at": updated]
    }

    private func listing(_ apps: [[String: Any]] = [], termsAccepted: Bool = true) -> [String: Any] {
        ["apps": apps, "limit": 10, "terms_version": "2026-11", "terms_accepted": termsAccepted, "can_publish": true]
    }

    private func described(_ request: PublishConsentRequest) -> [String: Any] {
        var result: [String: Any] = ["name": request.name, "folder": request.folder, "files": request.files,
                                     "bytes": request.bytes, "shows_terms": request.showsTerms]
        switch request.kind {
        case .publish: result["kind"] = "publish"
        case .replace(let url): result["kind"] = "replace"; result["url"] = url
        case .delete(let url): result["kind"] = "delete"; result["url"] = url
        }
        return result
    }

    // MARK: The shared contract

    func testEveryContractCase() async throws {
        let fixture = try PublishFixtures.json("cases.json")
        let chat = try XCTUnwrap(fixture["chat"] as? String)
        let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 61, "Every case in cases.json runs here")

        for entry in cases {
            let name = try XCTUnwrap(entry["name"] as? String)
            let argv = try XCTUnwrap(entry["argv"] as? [String], name)
            let expect = try XCTUnwrap(entry["expect"] as? [String: Any], name)
            let consent = try XCTUnwrap(entry["consent"] as? String, name)

            // The pack fixture stands at the folder path the command names, as real files.
            let files = try PublishTestFiles()
            if let folder = entry["folder"] as? String, argv.count > 1 { try files.place(folder, at: argv[1]) }
            let links = PublishedAppLinks(file: nil)
            for (folder, app) in entry["links"] as? [String: String] ?? [:] { links.set(app, chat: chat, folder: folder) }
            for (folder, pending) in entry["pending"] as? [String: [String: Any]] ?? [:] {
                links.setPending(try XCTUnwrap(pending["name"] as? String, name), known: pending["known"] as? [String] ?? [],
                                 chat: chat, folder: folder)
            }
            let server = PublishScriptedServer((entry["backend"] as? [[String: Any]] ?? []).map { Step(fixture: $0) })
            let answers: [String: PublishConsentAnswer] = ["accept": .accepted, "cancel": .cancelled, "needs_user": .needsUser]
            XCTAssertTrue(consent == "none" || answers[consent] != nil, "\(name): unknown consent \(consent)")
            let script = ConsentScript(answers[consent])

            let outcome = await PublishTool.perform(
                argv: [PublishTool.name] + argv,
                environment: environment(chat: chat, files: files, server: server, links: links,
                                         attended: entry["attended"] as? Bool ?? true) { script.ask($0) })

            XCTAssertEqual(outcome.exit, (expect["exit"] as? Int).map(Int32.init), "\(name): exit, error \(String(describing: outcome.error))")
            XCTAssertEqual(server.problems, [], "\(name): backend calls")
            XCTAssertEqual(server.unanswered, 0, "\(name): expected backend calls that were never made")
            if let data = expect["data"] {
                XCTAssertTrue(PublishFixtures.contains(outcome.data, data), "\(name): data \(String(describing: outcome.data))")
            }
            if let error = expect["error"] as? [String: Any] {
                let actual: [String: Any] = ["code": outcome.error?.code ?? "", "message": outcome.error?.message ?? ""]
                XCTAssertTrue(PublishFixtures.contains(actual, error), "\(name): error \(actual)")
                XCTAssertNil(outcome.data, "\(name): a failure carries no data")
                XCTAssertFalse(outcome.error?.message.isEmpty ?? true, "\(name): an error says what happened")
            } else {
                XCTAssertNil(outcome.error, "\(name): unexpected error")
            }

            // The sheet shows exactly when the case says someone answers it.
            XCTAssertEqual(script.asked.count, consent == "none" ? 0 : 1, "\(name): times asked")
            if let asked = expect["asked"] {
                if asked is NSNull {
                    XCTAssertTrue(script.asked.isEmpty, "\(name): must not ask")
                } else if let request = script.asked.first {
                    XCTAssertTrue(PublishFixtures.contains(described(request), asked), "\(name): asked \(described(request))")
                }
            }
            if let after = expect["links_after"] as? [String: String] {
                XCTAssertEqual(links.all(chat: chat), after, "\(name): links afterwards")
            }
            if let after = expect["pending_after"] as? [String: String] {
                XCTAssertEqual(links.allPending(chat: chat), after, "\(name): pending afterwards")
            }
            for (folder, known) in expect["pending_known_after"] as? [String: [String]] ?? [:] {
                XCTAssertEqual(links.pendingKnown(chat: chat, folder: folder).sorted(), known.sorted(), "\(name): apps known before the attempt")
            }

            // The envelope the agent reads carries the same result.
            let text = PublishTool.render(outcome, tool: PublishTool.name, compact: true, quiet: false)
            let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], name)
            XCTAssertEqual(envelope["ok"] as? Bool, outcome.exit == 0, name)
            XCTAssertEqual(envelope["tool"] as? String, "senko-publish", name)
            if let data = expect["data"] { XCTAssertTrue(PublishFixtures.contains(envelope["data"], data), name) }
            if let error = expect["error"] { XCTAssertTrue(PublishFixtures.contains(envelope["error"], error), name) }
        }
    }

    // MARK: Which folder is packed

    /// Runs a deploy of `path` against a backend that accepts a first deploy, and returns what happened.
    private func deploy(_ path: String, files: PublishTestFiles, cwd: String = "/") async -> (outcome: PublishTool.Outcome, asked: [PublishConsentRequest], server: PublishScriptedServer) {
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing()),
            Step("POST", "/v1/apps/deploy", json: ["id": id, "url": url, "status": "active"]),
        ])
        let script = ConsentScript(.accepted)
        let outcome = await PublishTool.perform(
            argv: ["senko-publish", "deploy", path],
            environment: environment(files: files, server: server, links: PublishedAppLinks(file: nil), cwd: cwd) { script.ask($0) })
        return (outcome, script.asked, server)
    }

    func testFolderThatIsALinkIsNeverPacked() async throws {
        let files = try PublishTestFiles()
        // "Memory": outside the roots, and a perfectly good app folder if a link were followed.
        let memory = files.base.appendingPathComponent("memory")
        try FileManager.default.copyItem(at: PublishFixtures.pack("plain"), to: memory)
        let workspace = try XCTUnwrap(files.root("/var/senko/workspace"))
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("x"), withDestinationURL: memory)
        // A relative link, as `ln -s ../memory x` in the guest would make.
        XCTAssertEqual(symlink("../memory", workspace.appendingPathComponent("y").path), 0)

        for path in ["/var/senko/workspace/x", "/var/senko/workspace/y"] {
            let run = await deploy(path, files: files)
            XCTAssertEqual(run.outcome.error?.code, "usage", path)
            XCTAssertEqual(run.outcome.exit, 2, path)
            XCTAssertTrue(run.asked.isEmpty, "\(path): no sheet may name a folder that is a link")
            XCTAssertEqual(run.server.requests.count, 0, path)
        }
    }

    func testFolderBelowALinkedParentIsNeverPacked() async throws {
        let files = try PublishTestFiles()
        let memory = files.base.appendingPathComponent("memory")
        try FileManager.default.createDirectory(at: memory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: PublishFixtures.pack("plain"), to: memory.appendingPathComponent("app"))
        let workspace = try XCTUnwrap(files.root("/var/senko/workspace"))
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("parent"), withDestinationURL: memory)
        // The file system itself would follow the link: this is what the command must not do.
        XCTAssertTrue(FileManager.default.fileExists(atPath: workspace.appendingPathComponent("parent/app/index.html").path))

        let run = await deploy("/var/senko/workspace/parent/app", files: files)
        XCTAssertEqual(run.outcome.error?.code, "usage")
        XCTAssertTrue(run.asked.isEmpty)
        XCTAssertEqual(run.server.requests.count, 0)

        // The same folder, really there, publishes.
        try FileManager.default.removeItem(at: workspace.appendingPathComponent("parent"))
        try files.place("plain", at: "/var/senko/workspace/parent/app")
        let real = await deploy("/var/senko/workspace/parent/app", files: files)
        XCTAssertEqual(real.outcome.exit, 0)
        XCTAssertEqual(real.asked.first?.folder, "/var/senko/workspace/parent/app")
        XCTAssertEqual(real.server.problems, [])
    }

    func testFolderSwappedForALinkAfterItWasFoundStillPacksTheFolderFound() throws {
        let files = try PublishTestFiles()
        try files.place("nested", at: trip)
        let workspace = try XCTUnwrap(files.root("/var/senko/workspace"))
        let opened = try XCTUnwrap(PublishFolder.open(root: workspace, below: ["trip"]))
        // The agent moves the folder away and puts a link to another one in its place.
        try FileManager.default.moveItem(at: workspace.appendingPathComponent("trip"), to: workspace.appendingPathComponent("moved"))
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("trip"), withDestinationURL: PublishFixtures.pack("plain"))
        let package = try PublishPacker.pack(directory: opened.descriptor, fallbackName: "trip")
        XCTAssertEqual(package.files.map(\.path), ["a/b/two.txt", "a/one.txt", "index.html"])
        XCTAssertNil(PublishFolder.open(root: workspace, below: ["trip"]))
    }

    func testPathsAreTakenAsWritten() {
        func parsed(_ path: String, cwd: String = "/") -> String? { PublishFolder.parse(path, cwd: cwd)?.folder }
        XCTAssertEqual(parsed("/var/senko/workspace/trip"), "/var/senko/workspace/trip")
        XCTAssertEqual(parsed("/var/senko//workspace/./trip/"), "/var/senko/workspace/trip")
        XCTAssertEqual(parsed("/var/senko/mounts/vault/site"), "/var/senko/mounts/vault/site")
        XCTAssertEqual(PublishFolder.parse("/var/senko/mounts/vault/site", cwd: "/")?.root, "/var/senko/mounts/vault")
        XCTAssertEqual(parsed("trip/web", cwd: "/var/senko/workspace"), "/var/senko/workspace/trip/web")
        XCTAssertEqual(parsed(".", cwd: "/var/senko/workspace/trip"), "/var/senko/workspace/trip")
        for refused in ["/var/senko/workspace", "/var/senko/workspace/", "/var/senko/shared", "/var/senko/attachments",
                        "/var/senko/mounts", "/var/senko/mounts/vault", "/var/senko/workspace/trip/..",
                        "/var/senko/workspace/a/../trip", "/var/senko/memory/notes", "/var/senko/workspacex/trip",
                        "/etc", "/", "", "/var/senko/offloads/x"] {
            XCTAssertNil(parsed(refused), refused)
        }
        XCTAssertNil(parsed("../memory", cwd: "/var/senko/workspace"))
        XCTAssertNil(parsed("trip", cwd: "/root"))
    }

    func testRelativeFolderIsTakenFromWhereTheCommandRan() async throws {
        let files = try PublishTestFiles()
        try files.place("nested", at: trip)
        let run = await deploy("trip", files: files, cwd: "/var/senko/workspace")
        XCTAssertEqual(run.outcome.exit, 0)
        XCTAssertEqual(run.asked.first?.folder, trip)
    }

    func testFolderOutsideTheChatsFilesIsRefusedEvenWhenSomethingIsThere() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        try FileManager.default.copyItem(at: PublishFixtures.pack("plain"), to: files.base.appendingPathComponent("vault/index-app"))
        for path in ["/etc", "/var/senko/memory/notes", "/var/senko/workspace", "/var/senko/workspacex/trip",
                     "/var/senko/workspace/trip/../trip", "/var/senko/mounts/vault", "/var/senko/mounts/other/app",
                     "/var/senko/workspace/trip/index.html", "/var/senko/workspace/nope"] {
            let run = await deploy(path, files: files)
            XCTAssertEqual(run.outcome.exit, 2, path)
            XCTAssertTrue(run.asked.isEmpty, path)
            XCTAssertEqual(run.server.requests.count, 0, path)
        }
        let mounted = await deploy("/var/senko/mounts/vault/index-app", files: files)
        XCTAssertEqual(mounted.outcome.exit, 0)
    }

    // MARK: Beyond the fixtures

    func testSecondDeployOfAFolderWhileOneWaitsIsToldItIsBusy() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing()),
            Step("POST", "/v1/apps/deploy", body: ["app_id": NSNull()], json: ["id": id, "url": url, "status": "active"]),
        ])
        let links = PublishedAppLinks(file: nil)
        let consent = PublishConsentCoordinator.forTests()
        let waiting = environment(files: files, server: server, links: links) { await consent.ask($0) }
        let first = Task { await PublishTool.perform(argv: ["senko-publish", "deploy", self.trip], environment: waiting) }
        for _ in 0..<2_000 where consent.current == nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertNotNil(consent.current)

        let second = await PublishTool.perform(argv: ["senko-publish", "deploy", trip], environment: waiting)
        XCTAssertEqual(second.error?.code, "deploy_in_progress")
        XCTAssertEqual(second.exit, 8)
        XCTAssertEqual(consent.waitingCount, 1, "One sheet for the folder")

        if let request = consent.current { consent.answer(request.id, .accepted) }
        let outcome = await first.value
        XCTAssertEqual(outcome.exit, 0)
        XCTAssertEqual(links.all(chat: "chat-1"), [trip: id])
        XCTAssertEqual(server.problems, [])
        XCTAssertEqual(server.unanswered, 0, "One app was published")

        // The claim is released: the folder deploys again, to the same app, without asking.
        let again = PublishScriptedServer([Step("POST", "/v1/apps/deploy", body: ["app_id": id], json: ["id": id, "url": url, "status": "active"])])
        let later = await PublishTool.perform(argv: ["senko-publish", "deploy", trip],
                                              environment: environment(files: files, server: again, links: links) { _ in .cancelled })
        XCTAssertEqual(later.exit, 0)
        XCTAssertEqual(again.problems, [])
    }

    func testFailedDeployReleasesTheFolder() async throws {
        let files = try PublishTestFiles()
        try files.place("no-index", at: trip)
        let links = PublishedAppLinks(file: nil)
        for _ in 0..<2 {
            let outcome = await PublishTool.perform(
                argv: ["senko-publish", "deploy", trip],
                environment: environment(files: files, server: PublishScriptedServer([]), links: links) { _ in .accepted })
            XCTAssertEqual(outcome.error?.code, "missing_index")
        }
    }

    func testDeletedFolderStillListsItsAppAndANewFolderAtThatPathUpdatesIt() async throws {
        let files = try PublishTestFiles()
        let links = PublishedAppLinks(file: nil)
        links.set(id, chat: "chat-1", folder: trip)
        let apps = listing([["id": id, "name": "Trip planner", "url": url, "status": "active",
                             "paused_reason": NSNull(), "updated_at": "2026-11-23T10:00:00+00:00"]])

        // The folder is gone: deploy says so, and the record stays.
        let gone = PublishScriptedServer([Step("GET", "/v1/apps", json: apps)])
        let missing = await PublishTool.perform(argv: ["senko-publish", "deploy", trip],
                                                environment: environment(files: files, server: gone, links: links) { _ in .accepted })
        XCTAssertEqual(missing.exit, 2)
        let listed = await PublishTool.perform(argv: ["senko-publish", "list"],
                                               environment: environment(files: files, server: gone, links: links) { _ in .accepted })
        XCTAssertTrue(PublishFixtures.contains(listed.data, ["apps": [["id": id, "folder": trip]]]))
        XCTAssertEqual(gone.problems, [])

        // Another chat lists the same app without a folder.
        let other = PublishScriptedServer([Step("GET", "/v1/apps", json: apps)])
        let elsewhere = await PublishTool.perform(argv: ["senko-publish", "list"],
                                                  environment: environment(chat: "chat-2", files: files, server: other, links: links) { _ in .accepted })
        XCTAssertTrue(PublishFixtures.contains(elsewhere.data, ["apps": [["id": id, "folder": NSNull()]]]))

        try files.place("nested", at: trip)
        let back = PublishScriptedServer([Step("POST", "/v1/apps/deploy", body: ["app_id": id], json: ["id": id, "url": url, "status": "active"])])
        let script = ConsentScript(nil)
        let outcome = await PublishTool.perform(
            argv: ["senko-publish", "deploy", trip],
            environment: environment(files: files, server: back, links: links) { script.ask($0) })
        XCTAssertEqual(outcome.exit, 0)
        XCTAssertTrue(script.asked.isEmpty)
        XCTAssertEqual(back.problems, [])
    }

    func testFolderNameIsTheGuestFoldersWhenThereIsNoManifest() async throws {
        let files = try PublishTestFiles()
        try files.place("nested", at: trip)
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing()),
            Step("POST", "/v1/apps/deploy", body: ["name": "trip"], files: 3, json: ["id": id, "url": url, "status": "active"]),
        ])
        let script = ConsentScript(.accepted)
        let outcome = await PublishTool.perform(
            argv: ["senko-publish", "deploy", trip],
            environment: environment(files: files, server: server, links: PublishedAppLinks(file: nil)) { script.ask($0) })
        XCTAssertEqual(outcome.exit, 0)
        XCTAssertEqual(script.asked.first?.name, "trip")
        XCTAssertEqual(script.asked.first?.bytes, 18)
        XCTAssertEqual(server.problems, [])
    }

    func testSheetShowsTheCleanedNameAndANameOfOnlyControlCharactersFallsThrough() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        for (given, shown) in [("  Trip\n\tplanner\u{202E}\u{07} 2  ", "Trip planner 2"), ("\u{07}\u{202E}", "Trip planner")] {
            let server = PublishScriptedServer([
                Step("GET", "/v1/apps", json: listing()),
                Step("POST", "/v1/apps/deploy", body: ["name": shown], json: ["id": id, "url": url, "status": "active"]),
            ])
            let script = ConsentScript(.accepted)
            let outcome = await PublishTool.perform(
                argv: ["senko-publish", "deploy", trip, "--name", given],
                environment: environment(files: files, server: server, links: PublishedAppLinks(file: nil)) { script.ask($0) })
            XCTAssertEqual(outcome.exit, 0, shown)
            XCTAssertEqual(script.asked.first?.name, shown)
            XCTAssertEqual(server.problems, [], shown)
        }
    }

    func testNobodyThereMakesNoCallForAnyDeployOrDelete() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let linked = PublishedAppLinks(file: nil)
        linked.set(id, chat: "chat-1", folder: trip)
        let runs: [([String], PublishedAppLinks)] = [
            (["deploy", trip], PublishedAppLinks(file: nil)), (["deploy", trip], linked),
            (["deploy", trip, "--app", id], linked), (["delete", id], linked), (["delete", url], linked),
        ]
        for (argv, links) in runs {
            let server = PublishScriptedServer([])
            let script = ConsentScript(nil)
            let outcome = await PublishTool.perform(
                argv: ["senko-publish"] + argv,
                environment: environment(files: files, server: server, links: links, attended: false) { script.ask($0) })
            let what = argv.joined(separator: " ")
            XCTAssertEqual(outcome.error?.code, "needs_user", what)
            XCTAssertEqual(outcome.exit, 3, what)
            XCTAssertTrue(script.asked.isEmpty, what)
            XCTAssertEqual(server.requests.count, 0, what)
            XCTAssertEqual(links.allPending(chat: "chat-1"), [:], what)
        }
        XCTAssertEqual(linked.all(chat: "chat-1"), [trip: id])
    }

    func testAppThatIsStillListedKeepsItsLinkWhenADeploySaysNotFound() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let links = PublishedAppLinks(file: nil)
        links.set(id, chat: "chat-1", folder: trip)
        let notFound: [String: Any] = ["error": ["code": "not_found", "type": "senko_error", "message": "No such app."]]
        // The list fails, or arrives and still has the app: either way nothing proves it is gone.
        let replies: [Step] = [Step("GET", "/v1/apps", status: 0, json: nil), Step("GET", "/v1/apps", json: listing([app(id, "Trip planner")]))]
        for (reply, code) in zip(replies, ["unavailable", "not_found"]) {
            let server = PublishScriptedServer([Step("POST", "/v1/apps/deploy", status: 404, json: notFound), reply])
            let script = ConsentScript(nil)
            let outcome = await PublishTool.perform(
                argv: ["senko-publish", "deploy", trip],
                environment: environment(files: files, server: server, links: links) { script.ask($0) })
            XCTAssertEqual(outcome.error?.code, code)
            XCTAssertTrue(script.asked.isEmpty, code)
            XCTAssertEqual(links.all(chat: "chat-1"), [trip: id], code)
            XCTAssertEqual(server.unanswered, 0, code)
        }
    }

    func testPendingDeployPicksTheNewestUnlinkedAppOfThatName() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let links = PublishedAppLinks(file: nil)
        let linkedElsewhere = "22222222-2222-2222-2222-222222222222"
        let older = "33333333-3333-3333-3333-333333333333"
        let newest = "44444444-4444-4444-4444-444444444444"
        links.set(linkedElsewhere, chat: "chat-9", folder: "/var/senko/workspace/other")
        links.setPending("Trip planner", chat: "chat-1", folder: trip)
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing([
                app(linkedElsewhere, "Trip planner", updated: "2026-11-23T12:00:00+00:00"),
                app(older, "Trip planner", updated: "2026-11-23T09:00:00+00:00"),
                app(newest, "Trip planner", updated: "2026-11-23T11:00:00.250+00:00"),
                app("55555555-5555-5555-5555-555555555555", "trip planner", updated: "2026-11-23T13:00:00+00:00"),
            ])),
            Step("POST", "/v1/apps/deploy", body: ["app_id": newest], json: ["id": newest, "url": url, "status": "active"]),
        ])
        let script = ConsentScript(.accepted)
        let outcome = await PublishTool.perform(
            argv: ["senko-publish", "deploy", trip],
            environment: environment(files: files, server: server, links: links) { script.ask($0) })
        XCTAssertEqual(outcome.exit, 0)
        XCTAssertEqual(outcome.data?["created"] as? Bool, false)
        XCTAssertEqual(script.asked.first?.kind, .replace(url: "https://4444.apps.example"), "The sheet names the address it replaces")
        XCTAssertEqual(server.problems, [])
        XCTAssertEqual(links.all(chat: "chat-1"), [trip: newest])
        XCTAssertEqual(links.allPending(chat: "chat-1"), [:])
    }

    func testAppThatExistedBeforeTheLostAttemptIsNeverAdoptedAndOneWithoutAnAddressAsksToPublish() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let existed = "33333333-3333-3333-3333-333333333333"
        let made = "44444444-4444-4444-4444-444444444444"
        var unfinished = app(made, "Trip planner")
        unfinished["url"] = NSNull()

        // Only the app that was already there has the name: a new app is made, and the note is replaced.
        let links = PublishedAppLinks(file: nil)
        links.setPending("Trip planner", known: [existed], chat: "chat-1", folder: trip)
        let fresh = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing([app(existed, "Trip planner")])),
            Step("POST", "/v1/apps/deploy", body: ["app_id": NSNull()], status: 0, json: nil),
        ])
        let first = ConsentScript(.accepted)
        let lost = await PublishTool.perform(argv: ["senko-publish", "deploy", trip],
                                             environment: environment(files: files, server: fresh, links: links) { first.ask($0) })
        XCTAssertEqual(lost.error?.code, "unavailable")
        XCTAssertEqual(first.asked.first?.kind, .publish)
        XCTAssertEqual(links.pendingKnown(chat: "chat-1", folder: trip), [existed])

        // The lost attempt's app shows up without an address yet: it is adopted, with the publish sheet.
        let retry = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing([app(existed, "Trip planner"), unfinished])),
            Step("POST", "/v1/apps/deploy", body: ["app_id": made], json: ["id": made, "url": url, "status": "active"]),
        ])
        let second = ConsentScript(.accepted)
        let outcome = await PublishTool.perform(argv: ["senko-publish", "deploy", trip],
                                                environment: environment(files: files, server: retry, links: links) { second.ask($0) })
        XCTAssertEqual(outcome.exit, 0)
        XCTAssertEqual(outcome.data?["created"] as? Bool, false)
        XCTAssertEqual(second.asked.first?.kind, .publish)
        XCTAssertEqual(retry.problems, [])
        XCTAssertEqual(links.all(chat: "chat-1"), [trip: made])
        XCTAssertEqual(links.allPending(chat: "chat-1"), [:])
    }

    func testNobodyThereStopsPauseAndResumeButNotReading() async throws {
        let files = try PublishTestFiles()
        let links = PublishedAppLinks(file: nil)
        for argv in [["pause", id], ["resume", id], ["pause", url], ["resume", url]] {
            let server = PublishScriptedServer([])
            let outcome = await PublishTool.perform(
                argv: ["senko-publish"] + argv,
                environment: environment(files: files, server: server, links: links, attended: false) { _ in .accepted })
            XCTAssertEqual(outcome.error?.code, "needs_user", argv.joined(separator: " "))
            XCTAssertEqual(outcome.exit, 3)
            XCTAssertEqual(server.requests.count, 0, argv.joined(separator: " "))
        }
        let reads: [([String], Step)] = [
            (["list"], Step("GET", "/v1/apps", json: listing([app(id, "Trip planner")]))),
            (["status", id], Step("GET", "/v1/apps", json: listing([app(id, "Trip planner")]))),
            (["errors", id], Step("GET", "/v1/apps/\(id)/errors", json: ["errors": [Any]()])),
        ]
        for (argv, step) in reads {
            let server = PublishScriptedServer([step])
            let outcome = await PublishTool.perform(
                argv: ["senko-publish"] + argv,
                environment: environment(files: files, server: server, links: links, attended: false) { _ in .accepted })
            XCTAssertEqual(outcome.exit, 0, argv.joined(separator: " "))
            XCTAssertEqual(server.problems, [])
        }
    }

    func testNothingIsPendingWhenTheRequestWasNeverSent() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let links = PublishedAppLinks(file: nil)
        // The terms are refused, so the deploy itself never goes out.
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing(termsAccepted: false)),
            Step("POST", "/v1/apps/terms", status: 0, json: nil),
        ])
        let outcome = await PublishTool.perform(
            argv: ["senko-publish", "deploy", trip],
            environment: environment(files: files, server: server, links: links) { _ in .accepted })
        XCTAssertEqual(outcome.error?.code, "unavailable")
        XCTAssertEqual(links.allPending(chat: "chat-1"), [:])
    }

    func testPauseByURLLooksTheAppUpFirst() async throws {
        let app: [String: Any] = ["id": id, "name": "Trip planner", "url": url, "status": "active"]
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: ["apps": [app], "limit": 10, "terms_accepted": true, "can_publish": true]),
            Step("POST", "/v1/apps/\(id)/pause", json: ["id": id, "name": "Trip planner", "url": url, "status": "paused", "paused_reason": "owner"]),
        ])
        let empty = try PublishTestFiles()
        let outcome = await PublishTool.perform(
            argv: ["senko-publish", "pause", "HTTPS://Trip-Planner-abc234.apps.example/"],
            environment: environment(files: empty, server: server, links: PublishedAppLinks(file: nil)) { _ in .accepted })
        XCTAssertEqual(outcome.exit, 0)
        XCTAssertEqual(outcome.data?["status"] as? String, "paused")
        XCTAssertEqual(server.problems, [])
        XCTAssertEqual(server.unanswered, 0)
    }

    func testAppIdsMatchExactly() async throws {
        let server = PublishScriptedServer([Step("GET", "/v1/apps", json: listing([app("abcdef01-1111-1111-1111-111111111111", "Trip planner")]))])
        let empty = try PublishTestFiles()
        let outcome = await PublishTool.perform(
            argv: ["senko-publish", "status", "ABCDEF01-1111-1111-1111-111111111111"],
            environment: environment(files: empty, server: server, links: PublishedAppLinks(file: nil)) { _ in .accepted })
        XCTAssertEqual(outcome.error?.code, "not_found")
        XCTAssertEqual(outcome.exit, 6)
    }

    func testUsageErrors() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let server = PublishScriptedServer([])
        let cases: [[String]] = [
            ["deploy", trip, "extra"], ["deploy", trip, "--name"], ["deploy", trip, "--force"], ["list", "x"],
            ["status"], ["delete"], ["pause", id, "--name", "x"], ["--name", "x"],
            ["deploy", trip, "--name", ""], ["deploy", trip, "--name", "   "], ["deploy", trip, "--name="],
            ["deploy", trip, "--app", ""], ["deploy", "--", trip],
        ]
        for argv in cases {
            let outcome = await PublishTool.perform(
                argv: ["senko-publish"] + argv,
                environment: environment(files: files, server: server, links: PublishedAppLinks(file: nil)) { _ in .accepted })
            XCTAssertEqual(outcome.exit, 2, argv.joined(separator: " "))
            XCTAssertEqual(outcome.error?.code, "usage", argv.joined(separator: " "))
        }
        XCTAssertEqual(server.requests.count, 0)
    }

    func testExitStatusForEachKindOfError() {
        let expected: [(String, Int, Int32)] = [
            ("usage", 0, 2), ("needs_user", 0, 3), ("cancelled", 0, 4), ("unavailable", 0, 5), ("unavailable", 404, 5),
            ("unavailable", 401, 5), ("unavailable", PublishError.noReply, 5),
            ("subscription_required", 402, 6), ("terms_required", 403, 6), ("blocked", 403, 6), ("app_limit", 409, 6),
            ("not_found", 404, 6), ("missing_index", 0, 7), ("too_large", 0, 7), ("too_large", 413, 7),
            ("too_many_files", 0, 7), ("folder_changed", 0, 7), ("bad_import", 400, 7), ("republish_required", 409, 7),
            ("bad_request", 400, 7), ("deploy_in_progress", 409, 8), ("publish_failed", 502, 9), ("publish_failed", 0, 9),
            ("something_new", 500, 9),
        ]
        for (code, status, exit) in expected {
            XCTAssertEqual(PublishTool.exit(for: PublishError(code: code, message: "m", status: status)), exit, "\(code) \(status)")
        }
    }

    func testOutputKeepsURLsReadableAndQuietPrintsOnlyTheData() throws {
        let outcome = PublishTool.Outcome(action: "deploy", exit: 0, data: ["url": url], error: nil)
        XCTAssertTrue(PublishTool.render(outcome, tool: "senko-publish", compact: true, quiet: false).contains(url))
        XCTAssertEqual(PublishTool.render(outcome, tool: "senko-publish", compact: true, quiet: true), "{\"url\":\"\(url)\"}")
        let failed = PublishTool.Outcome.failure("deploy", PublishError(code: "cancelled", message: "No."))
        let quiet = PublishTool.render(failed, tool: "senko-publish", compact: true, quiet: true)
        let error = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(quiet.utf8)) as? [String: String])
        XCTAssertEqual(error, ["code": "cancelled", "message": "No."])
    }

    func testCommandIsRegisteredAndThePromptStatesItsRules() {
        let prompt = AgentPrompt.base(identity: "", modelCount: 1)
        XCTAssertTrue(prompt.contains("senko-publish deploy <folder>"))
        for rule in ["do not try again unless they ask", "tell the user the app is ready to publish", "never publish unasked",
                     "shows the user a sheet that only they can answer", "Run `senko-publish --help` before the first deploy"] {
            XCTAssertTrue(prompt.contains(rule), rule)
        }
        // What the prompt leaves to the help.
        for rule in ["only as that single first line", "Server code cannot call other sites", "20 MB", "1,000 files",
                     "dot-files and", "--app ID", "--delete-class NAME", "at most 1 MB", "ASSETS",
                     "not workspace itself and not a whole mount", "import { DurableObject } from \"cloudflare:workers\";",
                     "senko-publish errors <app>"] {
            XCTAssertTrue(PublishTool.help.contains(rule), rule)
        }
        let web = prompt.range(of: "Web apps and games are used on this phone")
        let publishing = prompt.range(of: "Publishing: `senko-publish")
        XCTAssertNotNil(web)
        XCTAssertNotNil(publishing)
        if let web, let publishing { XCTAssertLessThan(web.lowerBound, publishing.lowerBound) }
    }
}
