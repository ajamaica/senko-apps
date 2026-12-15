import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/artifact/fixtures (Android: ArtifactBlockTest).
final class ArtifactBlockTests: XCTestCase {
    func testFixtureCases() throws {
        for c in try SharedBlockFixtures.blockCases("artifact") {
            let b = ArtifactBlock.parse(c.body)
            guard let e = c.expect else { XCTAssertNil(b, c.name); continue }
            let block = try XCTUnwrap(b, c.name)
            XCTAssertEqual(block.title, e.fixtureString("title"), c.name)
            XCTAssertEqual(block.description, e.fixtureString("description"), c.name)
            XCTAssertEqual(block.kind.rawValue, e.fixtureString("kind"), c.name)
            XCTAssertEqual(block.subtitle, e.fixtureString("subtitle"), c.name)
            XCTAssertEqual(block.openURL?.absoluteString, e.fixtureString("open"), c.name)
        }
    }

    func testCardHeight() throws {
        var b = try XCTUnwrap(ArtifactBlock.parse(#"{"title":"T","path":"/var/senko/workspace/a.html"}"#))
        XCTAssertEqual(ArtifactCardModel.cardHeight(for: b), 12 + 48 + 16)
        b.description = "d"
        XCTAssertEqual(ArtifactCardModel.cardHeight(for: b), 12 + 48 + 16 + 36)
    }

    func testRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "Artifact") == ArtifactBlockRenderer.self)
    }
}
