#if DEBUG
import Foundation

/// Debug builds only (compiled out of release): git repositories for the Git tab's tests, made on the device with no git
/// program. `initRepository` writes the few files a repository starts as (the engine commits into it afterwards);
/// `seed` builds the UI tests' `repo` project (`-codeGitSeed <flags>` with `-codeTestFolder` and `-codeTestRemotes`): see
/// `CodeGitTabUITests` for the flags. Every remote is a `file://` bare repository inside the engine's testRemoteRoot.
enum CodeGitFixtures {
    static let author = CodeCommitIdentity(name: "Test Person", email: "test@example.com")

    /// A new repository at `url` on `main` (made if missing): `HEAD`, `config`, `objects/` and `refs/` in `.git`, or in
    /// `url` itself when `bare`.
    static func initRepository(at url: URL, bare: Bool = false) throws {
        let git = bare ? url : url.appendingPathComponent(".git", isDirectory: true)
        let files = FileManager.default
        for folder in ["objects/info", "objects/pack", "refs/heads", "refs/tags"] {
            try files.createDirectory(at: git.appendingPathComponent(folder, isDirectory: true), withIntermediateDirectories: true)
        }
        try Data("ref: refs/heads/main\n".utf8).write(to: git.appendingPathComponent("HEAD"))
        let config = "[core]\n\trepositoryformatversion = 0\n\tfilemode = true\n\tbare = \(bare)\n"
        try Data(config.utf8).write(to: git.appendingPathComponent("config"))
    }

    /// An engine project for a folder outside the library (a second clone in a test), with its own trash and recovery
    /// folders under `scratch`. Close it with `closeProject()`.
    static func openSession(root: URL, scratch: URL) throws -> CodeSession {
        let trash = scratch.appendingPathComponent("Trash", isDirectory: true)
        let recovery = scratch.appendingPathComponent("Recovery", isDirectory: true)
        for folder in [trash, recovery] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        struct Request: Encodable { let root: String; let trash: String; let recovery: String }
        let output = try CodeNative.run(.openProject, json: CodeNative.encode(Request(root: root.path, trash: trash.path,
                                                                                       recovery: recovery.path)))
        return CodeSession(id: CodeProjectID(), project: output.project)
    }

    /// `file://` for a local folder (the engine refuses `%`, so the path goes in as it is).
    static func fileURL(_ folder: URL) -> String { "file://" + folder.standardizedFileURL.path }

    // MARK: Synchronous steps (the seed runs before the library lists)

    static func stage(_ session: CodeSession, _ paths: [String]) throws {
        for path in paths { _ = try session.git(.gitStage, ["path": path]) }
    }

    @discardableResult
    static func commit(_ session: CodeSession, _ message: String, author: CodeCommitIdentity = author) throws -> String {
        struct Request: Encodable { let message: String; let author: CodeCommitIdentity }
        struct Answer: Decodable { let oid: String }
        return try session.git(.gitCommit, Request(message: message, author: author)).decode(Answer.self).oid
    }

    static func push(_ session: CodeSession, url: String, expect: String, setUpstream: Bool) throws {
        struct Request: Encodable { let url: String; let remoteName: String; let branch: String; let expect: String; let setUpstream: Bool }
        try wait(try session.gitJob(.gitPush, Request(url: url, remoteName: "origin", branch: "main", expect: expect,
                                                      setUpstream: setUpstream)))
    }

    static func pull(_ session: CodeSession, url: String) throws {
        struct Request: Encodable { let url: String; let remoteName: String; let mode: PullMode; let branch: String }
        try wait(try session.gitJob(.gitPull, Request(url: url, remoteName: "origin", mode: .ff, branch: "main")))
    }

    /// Waits for a job's end on this thread; a failure throws.
    static func wait(_ job: UInt64) throws {
        struct Wait: Encodable { let job: UInt64; let afterSeq: UInt64; let timeoutMs: Int }
        var seq: UInt64 = 0
        while true {
            let bytes = try CodeNative.call(.jobWait, json: CodeNative.encode(Wait(job: job, afterSeq: seq, timeoutMs: 1000))).bytes
            guard let update = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { throw CodeFailure.limit }
            seq = (update["seq"] as? NSNumber)?.uint64Value ?? seq
            guard update["state"] as? String == "done" else { continue }
            guard (update["status"] as? NSNumber)?.intValue == 0 else {
                let failure = (update["result"] as? [String: Any])?["failure"] as? String ?? "internal"
                throw CodeFailure.git(CodeGitError(code: failure))
            }
            return
        }
    }

    static func write(_ text: String, _ rel: String, in root: URL) throws {
        try Data(text.utf8).write(to: root.appendingPathComponent(rel))
    }

    // MARK: The UI tests' project

    /// The `repo` project for `-codeGitSeed` (comma-separated flags after `repo`). Its settings go straight into
    /// `senko.json` (the settings store is the main actor's; this runs on the coordinator, before the library lists).
    static func seed(_ flags: Set<String>, store: CodeStore, testRemoteRoot: URL,
                     open: (CodeProjectID) throws -> CodeSession, close: (CodeProjectID) throws -> Void) throws {
        guard flags.contains("repo"), (try? store.recents())?.contains(where: { $0.title == "repo" }) != true else { return }
        let recent = try store.create(name: "repo")
        let root = store.library.appendingPathComponent("repo", isDirectory: true)
        try initRepository(at: root)
        try write("# repo\n\nA small project for the Git tab.\n", "README.md", in: root)
        try write("base\n", "a.txt", in: root)
        let session = try open(recent.id)
        defer { try? close(recent.id) }
        try stage(session, ["README.md", "a.txt"])
        var head = try commit(session, "First commit")
        var shallowAt: String?
        if flags.contains("shallow") {
            try write("b\n", "b.txt", in: root)
            try stage(session, ["b.txt"])
            shallowAt = try commit(session, "Second commit")
            try write("c\n", "c.txt", in: root)
            try stage(session, ["c.txt"])
            head = try commit(session, "Third commit")
        }
        try FileManager.default.createDirectory(at: testRemoteRoot, withIntermediateDirectories: true)
        let origin = testRemoteRoot.appendingPathComponent("origin.git", isDirectory: true)
        try? FileManager.default.removeItem(at: origin)
        try initRepository(at: origin, bare: true)
        let url = fileURL(origin)
        try push(session, url: url, expect: head, setUpstream: true)
        // Cut off after the second commit, as a shallow clone of depth 2 would be (the remote has them all).
        if let shallowAt { try write(shallowAt + "\n", ".git/shallow", in: root) }

        if flags.contains("diverged") {
            // Someone else's commit on the remote changes a.txt's line…
            let other = store.appData.appendingPathComponent("GitSeed/other", isDirectory: true)
            try? FileManager.default.removeItem(at: other)
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            try initRepository(at: other)
            let theirs = try openSession(root: other, scratch: store.appData.appendingPathComponent("GitSeed/data", isDirectory: true))
            defer { try? theirs.closeProject() }
            try pull(theirs, url: url)
            try write("theirs\n", "a.txt", in: other)
            try stage(theirs, ["a.txt"])
            try push(theirs, url: url, expect: try commit(theirs, "Their change"), setUpstream: false)
            // …and so does this device's.
            try write("mine\n", "a.txt", in: root)
            try stage(session, ["a.txt"])
            try commit(session, "My change")
        } else if flags.contains("ahead") {
            try write("base\nmore\n", "a.txt", in: root)
            try stage(session, ["a.txt"])
            try commit(session, "Local change")
        }
        if flags.contains("changes") {
            try write("# repo\n\nA small project for the Git tab, edited.\n", "README.md", in: root)
            try write("notes\n", "notes.txt", in: root)
        }

        var settings = CodeProjectSettings(commitIdentity: author)
        if !flags.contains("unstored") { settings.remotes["origin"] = url }
        if flags.contains("github") { settings.remotes["origin"] = "https://github.com/octo-org/octo-repo.git" }
        let folder = store.appData.appendingPathComponent(recent.id.raw.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(settings).write(to: folder.appendingPathComponent("senko.json"), options: .atomic)
    }

    /// The flags of `-codeGitSeed` ("repo,changes"), empty when the launch has none or isn't a test store's.
    static var launchFlags: Set<String> {
        guard UserDefaults.standard.string(forKey: "codeTestFolder") != nil,
              let value = UserDefaults.standard.string(forKey: "codeGitSeed") else { return [] }
        return Set(value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }
}
#endif
