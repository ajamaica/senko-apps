import XCTest
@testable import Senko

/// The open fixture project (`VideosWorker.createFixture`: a 6 s matte on V1 under a 2 s title).
@MainActor
func videosAskFixtureProject(_ model: VideosModel) async throws -> VideoProject {
    let projects = try await model.worker.list()
    return try XCTUnwrap(projects.first { $0.title == "Transport fixture" })
}

/// The chat agent (senko-videos, action 16) adds a 1 s matte to the open project, as the agent tool does. Nothing is
/// posted: the editor learns of it only through the engine.
@MainActor
func videosAskOutsideEdit(_ model: VideosModel) async throws {
    let project = try await videosAskFixtureProject(model)
    let library = try VideosWorker.directory()
    let inspected = try JSONDecoder().decode(VideoJSON.self, from: VideoSession.agent(["inspect", project.id.uuidString], library: library))
    let version = inspected["version"].text.isEmpty ? inspected["output"]["version"] : inspected["version"]
    let request = try String(decoding: VideoJSON.object(["version": version, "id": .string("file.newColorMatte"),
                                                         "params": .object(["color": .string("#2040c0"), "seconds": .integer(1)])]).data(), as: UTF8.self)
    _ = try VideoSession.agent(["run", project.id.uuidString, request], library: library)
}

/// A model with the UI-test fixture open (a fresh project, removed at teardown).
@MainActor
func videosAskEditor(_ test: XCTestCase) async throws -> VideosModel {
    let model = VideosModel()
    await model.perform { model.snapshot = try await model.worker.createFixture(); model.open = true; try await model.update() }?.value
    XCTAssertNil(model.error)
    XCTAssertTrue(model.open)
    let project = try await videosAskFixtureProject(model)
    test.addTeardownBlock {
        await MainActor.run { model.dropAsk() }
        for _ in 0..<500 where await MainActor.run(body: { model.busy }) { try? await Task.sleep(for: .milliseconds(20)) }
        await MainActor.run { model.close() }
        for _ in 0..<500 where await MainActor.run(body: { model.open || model.busy }) { try? await Task.sleep(for: .milliseconds(20)) }
        try? FileManager.default.removeItem(at: project.root)
    }
    return model
}

extension VideosModel {
    /// Test reads: History's labels and serial, the clips of the video tracks, the first clip's id on V1 and the title's.
    var askPast: [String] { snapshot["history"]["past"].array.map(\.text) }
    var askSerial: Int64 { snapshot["history"]["serial"].int }
    var askVideo: VideoJSON { snapshot["sequence"]["video"] }
    var askMatte: Int64 { snapshot["sequence"]["video"].array.first?["items"].array.first?["clip"].int ?? -1 }
}

/// Counts notices (main-queue observer bookkeeping for one test).
final class VideosAskPosts: @unchecked Sendable { var count = 0 }
