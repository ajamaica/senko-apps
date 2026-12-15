import Foundation
@testable import Senko

/// The Slides tests' shared case files under `src/` (src/shared/decks/ui/*.json, the engine catalog
/// src/shared/core/decks/engine/controls.json), found by walking up from this file. The one loader for
/// SlideShortcutsTests and SlideCanvasTests. Android twin: SlidesSharedCases.kt.
enum SlidesSharedCases {
    static func json(_ path: String, file: StaticString = #filePath) throws -> DeckValue {
        var dir = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
        while dir.path != "/" {
            let candidate = dir.appendingPathComponent("src/" + path)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return try JSONDecoder().decode(DeckValue.self, from: Data(contentsOf: candidate))
            }
            dir = dir.deletingLastPathComponent()
        }
        throw NSError(domain: "SlidesSharedCases", code: 1, userInfo: [NSLocalizedDescriptionKey: "src/\(path) not found above \(file)"])
    }
}
