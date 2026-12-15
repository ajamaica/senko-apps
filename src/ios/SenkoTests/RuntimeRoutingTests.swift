import XCTest
@testable import Senko

/// Exercise production app services, not stand-ins for the Rust owner.
final class RuntimeRoutingTests: XCTestCase {
    func testResetPreservesHomeAndOriginalMigrationSource() async throws {
        try await Task.detached(priority: .userInitiated) {
            try SandboxKernel.shared.boot()
            let original = RootfsManager.shared.rootfsPath
            let sourceFiles = [".arch", "meta.db", "metadata.json", "data/bin/busybox"]
            let before = sourceFiles.map { try? Data(contentsOf: original.appendingPathComponent($0)) }
            let previous = try SandboxKernel.shared.activeDirectory()
            let path = "/root/.runtime-reset-" + UUID().uuidString
            let quoted = RuntimeBrowserFiles.quote(path)
            defer { try? RuntimeBrowserFiles.command("rm -f -- \(quoted) \(quoted).link") }
            try RuntimeBrowserFiles.command("printf retained > \(quoted); chmod 700 \(quoted); ln -s \(quoted) \(quoted).link")
            let backup = try SandboxKernel.shared.reset(keepUserData: true)
            XCTAssertNotNil(backup)
            XCTAssertNotEqual(try SandboxKernel.shared.activeDirectory(), previous)
            XCTAssertTrue(FileManager.default.fileExists(atPath: previous.appendingPathComponent("store/rootfs.bin").path))
            let check = ShellExecutor.executeCommandSync(
                "cat \(quoted).link; stat -c %a \(quoted)", timeout: 10, lineCallback: nil)
            XCTAssertEqual(check.exitCode, 0, check.errorOutput)
            XCTAssertEqual(check.output, "retained700\n")
            for (index, name) in sourceFiles.enumerated() {
                XCTAssertEqual(try? Data(contentsOf: original.appendingPathComponent(name)), before[index], name)
            }
        }.value
    }

    func testShellFileBrowserImportAndNativeCommandsShareRuntime() async throws {
        try await Task.detached(priority: .userInitiated) {
            try SandboxKernel.shared.boot()
            let root = "/root/.runtime-routing-" + UUID().uuidString
            let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            defer {
                try? RuntimeBrowserFiles.command("rm -rf -- " + RuntimeBrowserFiles.quote(root))
                try? FileManager.default.removeItem(at: source)
            }
            try SandboxKernel.shared.withFiles(writing: true) { files in
                try files.mkdir(root)
                try Data("app-to-shell 中文\n".utf8).write(to: files.path(root + "/input.txt", writing: true))
            }
            let read = ShellExecutor.executeCommandSync("cat " + RuntimeBrowserFiles.quote(root + "/input.txt"), timeout: 10, lineCallback: nil)
            XCTAssertEqual(read.exitCode, 0)
            XCTAssertEqual(read.output, "app-to-shell 中文\n")
            try RuntimeBrowserFiles.command("printf shell-to-app > " + RuntimeBrowserFiles.quote(root + "/output.txt"))
            let url = RuntimeBrowserFiles.root.appendingPathComponent(String(root.dropFirst()))
            let items = try RuntimeBrowserFiles.list(url)
            let output = try XCTUnwrap(items.first { $0.name == "output.txt" })
            let preview = try RuntimeBrowserFiles.preview(output)
            defer { try? FileManager.default.removeItem(at: preview.url.deletingLastPathComponent()) }
            XCTAssertEqual(try String(contentsOf: preview.url, encoding: .utf8), "shell-to-app")

            // More files than the native export-grant limit must still import
            // through a single directory grant, and existing files stay intact.
            for index in 0..<80 {
                try Data("file-\(index)".utf8).write(to: source.appendingPathComponent("\(index).txt"))
            }
            try RuntimeBrowserFiles.importFile(source, to: root + "/imported")
            XCTAssertEqual(try RuntimeBrowserFiles.list(url.appendingPathComponent("imported")).count, 80)
            XCTAssertThrowsError(try RuntimeBrowserFiles.importFile(source, to: root + "/output.txt"))
            try SandboxKernel.shared.withFiles { files in
                XCTAssertEqual(try files.read(root + "/output.txt"), Data("shell-to-app".utf8))
                XCTAssertEqual(try files.read(root + "/imported/79.txt"), Data("file-79".utf8))
            }
            try FileManager.default.createSymbolicLink(at: source.appendingPathComponent("escape"), withDestinationURL: source.deletingLastPathComponent())
            XCTAssertThrowsError(try RuntimeBrowserFiles.importFile(source, to: root + "/rejected"))
            XCTAssertFalse(try RuntimeBrowserFiles.list(url).contains { $0.name == "rejected" || $0.name.hasPrefix(".senko-import-") })

            let native = ShellExecutor.executeCommandSync("apple-clipboard --help", timeout: 15, lineCallback: nil)
            XCTAssertEqual(native.exitCode, 0, native.errorOutput)
            XCTAssertTrue((native.output + native.errorOutput).contains("apple-clipboard"))
            let ffmpeg = ShellExecutor.executeCommandSync("ffmpeg -version", timeout: 15, lineCallback: nil)
            XCTAssertEqual(ffmpeg.exitCode, 0, ffmpeg.errorOutput)
            XCTAssertTrue(ffmpeg.output.contains("ffmpeg version"))
            try SandboxKernel.shared.checkpoint()
        }.value
    }

    func testConcurrentChatsAndTimeoutUseOwnedContexts() async throws {
        try await Task.detached {
            try SandboxKernel.shared.boot()
            // Also cover a fresh seed: legacy trees already contain /dev nodes.
            _ = try SandboxKernel.shared.reset(keepUserData: true)
        }.value
        let first = "runtime-a-" + UUID().uuidString
        let second = "runtime-b-" + UUID().uuidString
        defer {
            for sid in [first, second] {
                try? FileManager.default.removeItem(at: AIChatViewModel.senkoPersistentBase.appendingPathComponent(sid))
            }
        }
        async let a = ExecutionCoordinator.shared.execute(sessionId: first,
            command: "printf alpha > /var/senko/workspace/identity; cat /var/senko/workspace/identity", timeout: 10,
            lineCallback: { _ in }, pidCallback: { _ in })
        async let b = ExecutionCoordinator.shared.execute(sessionId: second,
            command: "printf beta > /var/senko/workspace/identity; cat /var/senko/workspace/identity", timeout: 10,
            lineCallback: { _ in }, pidCallback: { _ in })
        let values = try await (a, b)
        XCTAssertEqual(values.0.output, "alpha")
        XCTAssertEqual(values.1.output, "beta")
        let timeout = try await ExecutionCoordinator.shared.execute(sessionId: first,
            command: "sleep 120", timeout: 0.1, lineCallback: { _ in }, pidCallback: { _ in })
        XCTAssertEqual(timeout.exitCode, 124)
        let next = try await ExecutionCoordinator.shared.execute(sessionId: first,
            command: "cat /var/senko/workspace/identity", timeout: 10, lineCallback: { _ in }, pidCallback: { _ in })
        XCTAssertEqual(next.output, "alpha")
    }
}
