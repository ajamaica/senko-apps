import XCTest
@testable import Senko

/// Drives the production Videos wrapper through libsenko_core in the app, the library every
/// Rust engine links into (scripts/tests/filmcraft/SwiftBridge.swift runs the same steps on the
/// Mac; Android: NativeVideosTest).
final class VideosEngineTests: XCTestCase {
    func testCreateEditPreviewReopenAndAgentHelpThroughSenkoCore() throws {
        let library = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = library.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: library) }
        let params = try VideoJSON.object(["name": .string("Senko core"), "width": .integer(160), "height": .integer(90), "fps": .integer(24)]).data()
        let session = try VideoSession(root: root, create: params)
        let matte = try VideoJSON.object(["id": .string("file.newColorMatte"), "params": .object(["color": .string("#af451f"), "seconds": .integer(1)])]).data()
        let item = try JSONDecoder().decode(VideoJSON.self, from: session.call(5, matte).bytes)["output"]["item"]
        XCTAssertGreaterThan(item.int, 0)
        let place = try VideoJSON.object(["id": .string("timeline.place"), "params": .object(["item": item, "track": .string("V1"), "audio": .bool(false)])]).data()
        _ = try session.call(5, place)
        let frame = try VideoJSON.object(["frame": .integer(0)]).data()
        let image = try session.call(6, frame).bytes
        XCTAssertTrue(image.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
        XCTAssertThrowsError(try session.call(5, VideoJSON.object(["id": .string("file.open")]).data()))
        try session.close()

        let reopened = try VideoSession(root: root)
        let snapshot = try JSONDecoder().decode(VideoJSON.self, from: reopened.call(3).bytes)
        XCTAssertEqual(snapshot["sequence"]["durationFrames"].int, 24)
        XCTAssertEqual(try reopened.call(6, frame).bytes, image)
        try reopened.close()

        let help = try VideoSession.agent(["--help"], library: library)
        XCTAssertTrue(String(decoding: help, as: UTF8.self).contains("senko-videos"))
    }
}
