import XCTest
@testable import Senko

/// `senko-docs` with its document work on the Rust core (D3), as the app runs it, against the
/// expectations the core gives (src/shared/docs/wordcraft/ai/command-cases.json: new block ids,
/// WordCraft's model). Android: DocsCommandCoreTest.kt.
final class DocsCommandCoreTests: XCTestCase {
    @MainActor func testSharedCommandCasesOnTheRustCore() async throws {
        try await DocsCommandTests.replay("wordcraft/ai/command-cases.json") { name, file in
            try await DocsEngineCore.open(name: name, file: file)
        }
    }
}
