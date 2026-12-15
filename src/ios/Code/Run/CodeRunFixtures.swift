#if DEBUG
import Foundation

/// UI tests only (compiled out of release): `-codeRunMachine "<port>,<fingerprint>"` with `-codeTestFolder` saves the
/// loopback test build machine (`scripts/tests/code_ssh_test_server.sh`) as "Test Mac" (`me@127.0.0.1:<port>`) in the
/// test store and pins the host key the test read from the server's own `server.json`, so the Run tab's tests start
/// with a trusted machine. Settings › Build machines' own tests cover trusting; this only skips repeating it.
/// `-codeRunSuggestFiles YES` writes a Cargo.toml, a package.json (scripts test, lint) and a gradlew into the opened
/// project, so the tab has suggestions for this device and for a build machine.
@MainActor
enum CodeRunFixtures {
    private static var seeded = false

    static func seedIfAsked(root: URL?) async {
        guard UserDefaults.standard.string(forKey: "codeTestFolder") != nil else { return }
        if let root, UserDefaults.standard.string(forKey: "codeRunSuggestFiles") == "YES",
           !FileManager.default.fileExists(atPath: root.appendingPathComponent("package.json").path) {
            try? Data("[package]\nname = \"demo\"\n".utf8).write(to: root.appendingPathComponent("Cargo.toml"))
            try? Data(#"{"scripts":{"test":"node test.js","lint":"eslint ."}}"#.utf8).write(to: root.appendingPathComponent("package.json"))
            try? Data("#!/bin/sh\n".utf8).write(to: root.appendingPathComponent("gradlew"))
        }
        guard !seeded, let value = UserDefaults.standard.string(forKey: "codeRunMachine") else { return }
        seeded = true
        let parts = value.split(separator: ",", maxSplits: 1).map(String.init)
        guard parts.count == 2, let port = Int(parts[0]) else { return }
        let store = BuildMachineStore.shared
        if !store.machines.contains(where: { $0.name == "Test Mac" }) {
            try? store.save(BuildMachine(name: "Test Mac", host: "127.0.0.1", port: port, user: "me"))
        }
        guard await CodeCoordinator.shared.prepareEngine() else { return }
        struct Request: Encodable { let host: String; let port: Int; let fingerprint: String }
        let request = Request(host: "127.0.0.1", port: port, fingerprint: parts[1])
        _ = await Task.detached { try? CodeNative.call(.sshTrust, json: CodeNative.encode(request)) }.value
    }
}
#endif
