import XCTest
import Darwin
@testable import Senko

@MainActor final class PlayerToolContractTests: XCTestCase {
    private struct Output: Sendable { let code: Int32; let stdout: Data; let stderr: Data }
    private func run(_ args: [String]) async throws -> Output {
        try await Task.detached {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let out = folder.appendingPathComponent("out"), err = folder.appendingPathComponent("err")
            let output = Darwin.open(out.path, O_CREAT | O_WRONLY, S_IRUSR | S_IWUSR)
            let errors = Darwin.open(err.path, O_CREAT | O_WRONLY, S_IRUSR | S_IWUSR)
            guard output >= 0, errors >= 0 else { throw CocoaError(.fileWriteUnknown) }
            let code = PlayerTool.run(.init(tool: "apple-player", argv: ["apple-player"] + args, stdout: output, stderr: errors))
            Darwin.close(output); Darwin.close(errors)
            return Output(code: code, stdout: try Data(contentsOf: out), stderr: try Data(contentsOf: err))
        }.value
    }
    private func object(_ output: Output) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: output.stdout) as? [String: Any])
    }
    override func tearDown() async throws {
        if case .sessions(let sessions) = PlayerOffloadBridge.listSessions() {
            for session in sessions { _ = PlayerOffloadBridge.stopSession(session.id) }
        }
        GlobalAudioPlayer.shared.stop()
    }
    func testUnknownSessionUsesInvalidArgsButExitOneForEveryControl() async throws {
        for args in [["pause", "missing"], ["resume", "missing"], ["seek", "missing", "3"], ["status", "missing"], ["stop", "missing"]] {
            let output = try await run(args + ["--compact"]), result = try object(output)
            XCTAssertEqual(output.code, 1); XCTAssertTrue(output.stderr.isEmpty)
            XCTAssertEqual(Set(result.keys), ["ok", "tool", "action", "error", "timestamp"])
            XCTAssertEqual(result["tool"] as? String, "apple-player")
            XCTAssertEqual(result["action"] as? String, args.first)
            XCTAssertEqual(result["ok"] as? Bool, false)
            XCTAssertNotNil(ISO8601DateFormatter().date(from: try XCTUnwrap(result["timestamp"] as? String)))
            let error = try XCTUnwrap(result["error"] as? [String: String])
            XCTAssertEqual(error, ["code": "invalid_args", "message": "Session 'missing' not found"])
        }
    }
    func testMissingArgumentsRemainUsageExitTwoAndHelpStaysOnStderr() async throws {
        for args in [[], ["unknown"], ["play"], ["pause"], ["resume"], ["seek", "id"], ["status"], ["stop"]] {
            let output = try await run(args), result = try object(output)
            XCTAssertEqual(output.code, 2)
            XCTAssertEqual((result["error"] as? [String: String])?["code"], "invalid_args")
        }
        let help = try await run(["--help"])
        XCTAssertEqual(help.code, 0); XCTAssertTrue(help.stdout.isEmpty)
        XCTAssertTrue(String(decoding: help.stderr, as: UTF8.self).contains("apple-player"))
    }
    func testQuietErrorsAndMissingFileKeepTheirWireShape() async throws {
        let output = try await run(["play", "/does-not-exist/player-fixture.mp4", "-q"])
        XCTAssertEqual(output.code, 1)
        XCTAssertEqual(try object(output) as NSDictionary, ["code": "invalid_args", "message": "File not found: /does-not-exist/player-fixture.mp4"] as NSDictionary)
    }
    func testCompactAndQuietEmptyListKeepTheEnvelopeBoundary() async throws {
        let compact = try await run(["list", "--compact"]), envelope = try object(compact)
        XCTAssertEqual(compact.code, 0)
        XCTAssertEqual(envelope["ok"] as? Bool, true)
        XCTAssertEqual(String(decoding: compact.stdout, as: UTF8.self).filter { $0 == "\n" }.count, 1)
        let data = try XCTUnwrap(envelope["data"] as? [String: Any])
        XCTAssertEqual(data["count"] as? Int, 0)
        XCTAssertEqual((data["sessions"] as? [Any])?.count, 0)
        let quiet = try await run(["list", "-q"])
        XCTAssertEqual(try object(quiet) as NSDictionary, data as NSDictionary)
    }
    func testRealAudioPlayAndControlPassTypedResultsThroughTheWorkerThread() async throws {
        let media = try await PlayerMediaFixtures.make()
        defer { try? FileManager.default.removeItem(at: media.folder) }
        let played = try await run(["play", media.audio.path, "--compact"])
        XCTAssertEqual(played.code, 0)
        let envelope = try object(played), data = try XCTUnwrap(envelope["data"] as? [String: Any])
        let id = try XCTUnwrap(data["session_id"] as? String)
        XCTAssertEqual(data["media_type"] as? String, "audio")
        XCTAssertEqual(try XCTUnwrap(data["duration"] as? Double), 2, accuracy: 0.05)
        let paused = try await run(["pause", id, "-q"])
        XCTAssertEqual(try object(paused)["status"] as? String, "paused")
        let sought = try await run(["seek", id, "999", "-q"])
        XCTAssertEqual(try XCTUnwrap(object(sought)["current_time"] as? Double), 2, accuracy: 0.05)
        let lenient = try await run(["seek", id, "not-a-number", "-q"])
        XCTAssertEqual(try object(lenient)["current_time"] as? Double, 0)
        let stopped = try await run(["stop", id, "-q"])
        XCTAssertEqual(try object(stopped) as NSDictionary, ["session_id": id, "status": "stopped"] as NSDictionary)
    }
    func testUnsupportedMediaUsesInternalErrorExitOne() async throws {
        let media = try await PlayerMediaFixtures.make()
        defer { try? FileManager.default.removeItem(at: media.folder) }
        let output = try await run(["play", media.text.path, "-q"])
        XCTAssertEqual(output.code, 1)
        XCTAssertEqual(try object(output) as NSDictionary, ["code": "internal_error", "message": "Unsupported media file: \(media.text.path)"] as NSDictionary)
    }
}
