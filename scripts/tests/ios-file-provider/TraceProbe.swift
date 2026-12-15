import Foundation
enum FixtureClock { static let now = Date(timeIntervalSince1970: 1_700_000_000) }
enum FixtureContainer { static func url(forSecurityApplicationGroupIdentifier: String) -> URL? { URL(fileURLWithPath: CommandLine.arguments[1]) } }
@main struct Probe {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let folder = root.appendingPathComponent("SenkoConfig")
        let file = folder.appendingPathComponent("fp-sync-trace.log")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FPSyncTraceLog.log("fixture first")
        Thread.sleep(forTimeInterval: 0.3)
        let first = (try? Data(contentsOf: file)) ?? Data()
        FPSyncTraceLog.log("fixture second\ncontinued")
        Thread.sleep(forTimeInterval: 0.3)
        let second = (try? Data(contentsOf: file)) ?? Data()
        var output: [String: Any] = ["first": String(decoding: first, as: UTF8.self), "second": String(decoding: second, as: UTF8.self)]
        for size in [128_000, 256_000, 262_143, 262_144, 262_145, 512_000, 1_048_576, 2_097_152] {
            try Data(repeating: 120, count: size).write(to: file)
            FPSyncTraceLog.log("after large file")
            Thread.sleep(forTimeInterval: 0.3)
            let data = (try? Data(contentsOf: file)) ?? Data()
            output["size-\(size)"] = ["count": data.count, "prefix": String(decoding: data.prefix(100), as: UTF8.self), "suffix": String(decoding: data.suffix(100), as: UTF8.self)] as [String: Any]
        }
        try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .prettyPrinted]).write(to: root.appendingPathComponent("observations.json"))
    }
}
