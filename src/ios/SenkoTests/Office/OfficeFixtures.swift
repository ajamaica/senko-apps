import Foundation
@testable import Senko

/// Shared conformance fixtures in src/shared/docs (Android: OfficeFixtures.kt).
enum OfficeFixtures {
    /// This file lives in src/ios/SenkoTests/Office/.
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("shared/docs")

    static let templateNames = ["blank", "letter", "resume", "report"]

    static func fixture(_ name: String) -> URL { root.appendingPathComponent("fixtures/\(name)") }
    static func edge(_ name: String) -> URL { root.appendingPathComponent("edge/\(name)") }
    static func template(_ name: String) -> URL { root.appendingPathComponent("templates/\(name).docx") }
    /// Any file under src/shared/docs, by its path there.
    static func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    /// A JSON file under src/shared/docs, parsed.
    static func json(_ path: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(contentsOf: url(path)), options: [.fragmentsAllowed])
    }

    /// JSON equality that, unlike `NSDictionary ==`, keeps `true` and `1` apart,
    /// so iOS catches the same expected-file type errors Android does.
    static func sameJSON(_ a: Any, _ b: Any) -> Bool {
        switch (a, b) {
        case let (x as [String: Any], y as [String: Any]):
            return x.count == y.count && x.allSatisfy { key, value in y[key].map { sameJSON(value, $0) } ?? false }
        case let (x as [Any], y as [Any]):
            return x.count == y.count && zip(x, y).allSatisfy { sameJSON($0, $1) }
        case let (x as String, y as String):
            return x == y
        default:
            func isBool(_ v: Any) -> Bool { CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID() }
            guard let x = a as? NSNumber, let y = b as? NSNumber, isBool(a) == isBool(b) else { return false }
            return x == y
        }
    }

    /// A fresh empty directory for one test.
    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("office-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
