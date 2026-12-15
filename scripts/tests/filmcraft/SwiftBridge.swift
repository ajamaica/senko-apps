import Foundation
import SenkoVideos

@main struct SwiftBridgeTest {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let params = try VideoJSON.object(["name": .string("Swift bridge"), "width": .integer(160), "height": .integer(90), "fps": .integer(24)]).data()
        let session = try VideoSession(root: root, create: params)
        let library = root.deletingLastPathComponent()
        let agentInspection = try JSONDecoder().decode(VideoJSON.self, from: VideoSession.agent(["inspect", root.lastPathComponent], library: library))
        precondition(agentInspection["version"].text.count == 64)
        let agentEdit = try VideoJSON.object(["version": agentInspection["version"], "id": .string("mixer.setStrip"), "params": .object(["strip": .string("A1"), "volumeDb": .number(-6)])]).data()
        _ = try VideoSession.agent(["run", root.lastPathComponent, String(decoding: agentEdit, as: UTF8.self)], library: library)
        _ = try session.call(3)
        let command = try VideoJSON.object(["id": .string("file.newColorMatte"), "params": .object(["color": .string("#af451f"), "seconds": .integer(1)])]).data()
        let result = try JSONDecoder().decode(VideoJSON.self, from: session.call(5, command).bytes)
        let item = result["output"]["item"]
        precondition(item.int > 0)
        let place = try VideoJSON.object(["id": .string("timeline.place"), "params": .object(["item": item, "track": .string("V1"), "audio": .bool(false)])]).data()
        _ = try session.call(5, place)
        let image = try session.call(6, VideoJSON.object(["frame": .integer(0)]).data()).bytes
        precondition(image.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
        let started = try JSONDecoder().decode(VideoJSON.self, from: session.call(21, VideoJSON.object(["frame": .integer(0), "maxEdge": .integer(640)]).data()).bytes)
        let player = UInt64(started["player"].int)
        precondition(player > 0 && started["channels"].int == 2 && started["width"].int == 160)
        var status = SvPlayStatus()
        let deadline = Date().addingTimeInterval(30)
        repeat {
            precondition(sv_play_status(player, &status) == 0 && Date() < deadline, "the player reaches Playing")
        } while status.state != 1
        var sound = [Float](repeating: .nan, count: 512 * 2)
        precondition(sv_play_audio(player, &sound, 512) == 512 && !sound.contains { $0.isNaN })
        var pixels = [UInt8](repeating: 0, count: Int(status.width * status.height * 4))
        var shown: Int64 = -1
        precondition(sv_play_video(player, &pixels, pixels.count, &shown) == 1 && shown == 0)
        sv_play_stop(player)
        precondition(sv_play_status(player, &status) == -1)
        for _ in 0..<100 {
            _ = try session.call(3)
            do { _ = try session.call(5, VideoJSON.object(["id": .string("file.open")]).data()); preconditionFailure("Desktop file commands must fail.") }
            catch is VideoSession.Failure {}
        }
        try session.close()
        let reopened = try VideoSession(root: root)
        let snapshot = try JSONDecoder().decode(VideoJSON.self, from: reopened.call(3).bytes)
        precondition(snapshot["sequence"]["durationFrames"].int == 24)
        let reopenedImage = try reopened.call(6, VideoJSON.object(["frame": .integer(0)]).data()).bytes
        precondition(reopenedImage == image)
        try reopened.close()
        let bundler = try VideoSession(root: root)
        let bundle = try JSONDecoder().decode(VideoJSON.self, from: bundler.call(14).bytes)
        let importedRoot = root.appendingPathExtension("imported")
        try FileManager.default.createDirectory(at: importedRoot, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: importedRoot) }
        try FileManager.default.copyItem(at: root.appendingPathComponent("exports").appendingPathComponent(bundle["file"].text), to: importedRoot.appendingPathComponent("incoming.zip"))
        try bundler.close()
        let transferred = try VideoSession(root: importedRoot, bundle: true)
        let transferredImage = try transferred.call(6, VideoJSON.object(["frame": .integer(0)]).data()).bytes
        precondition(transferredImage == image)
        try transferred.close()
        print("Swift production wrapper: create, edit, preview, playback, errors, buffer release, close, reopen and project transfer passed.")
    }
}
