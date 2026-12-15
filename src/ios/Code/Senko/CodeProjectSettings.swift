import Foundation
import os

/// A project's Senko settings, kept in app data beside Phase 2's `state.json` (`<appData>/<id>/senko.json`), never in the
/// project folder and never with chat history. Android twin: code/senko/CodeProjectSettings.kt.
struct CodeProjectSettings: Codable, Equatable {
    /// Build machines the person allowed for this project (asked once per project; Phase 4 uses them).
    var trustedBuildMachines: Set<String> = []
    /// Who the project's commits are by (set from the GitHub account when the project is cloned from GitHub).
    var commitIdentity: CodeCommitIdentity?
    /// The remotes Senko uses, by name: the URL a clone came from, or one the person confirmed. Fetch, pull and push
    /// take their URL from here, never from the repository's own configuration (which the project can change).
    var remotes: [String: String] = [:]
    /// The project's saved run commands (the Run tab).
    var runCommands: [CodeRunCommand] = []
    /// Which build machine runs each language's server (Phase 5), by the engine's language id: the machine's id. Choosing
    /// one starts nothing; only the person's tap on a start card does. Schema 3 once any is set.
    var serverHosts: [String: String] = [:]
    var schema = 2

    init(trustedBuildMachines: Set<String> = [], commitIdentity: CodeCommitIdentity? = nil, remotes: [String: String] = [:],
         runCommands: [CodeRunCommand] = [], serverHosts: [String: String] = [:], schema: Int = 2) {
        self.trustedBuildMachines = trustedBuildMachines
        self.commitIdentity = commitIdentity
        self.remotes = remotes
        self.runCommands = runCommands
        self.serverHosts = serverHosts
        self.schema = schema
    }

    /// Fields past `schema` take their default when missing, so a later field never makes an older file unreadable,
    /// and a field that doesn't read keeps its default rather than losing the rest.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trustedBuildMachines = (try? c.decodeIfPresent(Set<String>.self, forKey: .trustedBuildMachines)) ?? []
        commitIdentity = try? c.decodeIfPresent(CodeCommitIdentity.self, forKey: .commitIdentity)
        remotes = (try? c.decodeIfPresent([String: String].self, forKey: .remotes)) ?? [:]
        runCommands = (try? c.decodeIfPresent([CodeRunCommand].self, forKey: .runCommands)) ?? []
        serverHosts = (try? c.decodeIfPresent([String: String].self, forKey: .serverHosts)) ?? [:]
        schema = (try? c.decodeIfPresent(Int.self, forKey: .schema)) ?? 1
    }
}

/// The name and address a project's commits are made with.
struct CodeCommitIdentity: Codable, Equatable, Sendable {
    var name: String
    var email: String
}

/// Reads and writes `senko.json` under `root` (Code's app data). Read from disk each time, so a project Phase 2 forgot
/// (its whole `<id>/` folder deleted, `CodeStore.forget`) never comes back with old settings.
@MainActor
final class CodeProjectSettingsStore {
    /// The app's (`-codeTestFolder` moves it with the rest of Code's app data).
    static let shared = CodeProjectSettingsStore(root: CodeStore.applicationStore().appData)

    private let root: URL

    init(root: URL) { self.root = root }

    func settings(_ id: CodeProjectID) -> CodeProjectSettings {
        guard let data = try? Data(contentsOf: url(id)),
              let settings = try? JSONDecoder().decode(CodeProjectSettings.self, from: data) else { return CodeProjectSettings() }
        return settings
    }

    /// Changes the project's settings and writes them at once (atomically). A write that fails keeps the old file and
    /// answers false.
    @discardableResult
    func update(_ id: CodeProjectID, _ change: (inout CodeProjectSettings) -> Void) -> Bool {
        var settings = settings(id)
        change(&settings)
        settings.schema = max(settings.schema, settings.serverHosts.isEmpty ? 2 : 3)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            try FileManager.default.createDirectory(at: url(id).deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(settings).write(to: url(id), options: .atomic)
            return true
        } catch {
            Logger(subsystem: "com.usesenko.app", category: "code.senko")
                .error("settings write failed: \(String(describing: type(of: error)), privacy: .public)")
            return false
        }
    }

    /// The project was forgotten. `CodeStore.forget` already deleted its folder; this removes the file if it is still
    /// there.
    func forget(_ id: CodeProjectID) {
        try? FileManager.default.removeItem(at: url(id))
    }

    private func url(_ id: CodeProjectID) -> URL {
        root.appendingPathComponent(id.raw.uuidString, isDirectory: true).appendingPathComponent("senko.json")
    }
}
