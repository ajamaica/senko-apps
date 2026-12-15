import CryptoKit
import Foundation
import XCTest
@testable import Senko

@MainActor
final class SkillCatalogClientTests: XCTestCase {
    private let bytes = Data("archive fixture".utf8)
    private func skill(id: String = "fixture", digest: String? = nil) -> CatalogSkill {
        CatalogSkill(id: id, name: "Fixture", description: "", compatibility: "",
                     sha256: digest ?? SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
    }
    private func expectFailure(_ body: () async throws -> Void) async {
        do { try await body(); XCTFail("Expected failure") } catch {}
    }
    func testSlugRejectedBeforeRequest() async {
        var requested = false
        let client = SkillCatalogClient(request: { _, _ in requested = true; return self.bytes })
        await expectFailure { try await client.install(self.skill(id: "../escape")) { _ in XCTFail("Must not import") } }
        XCTAssertFalse(requested)
    }
    func testTrailingNewlineSlugIsRejectedBeforeRequest() async {
        var requested = false
        let client = SkillCatalogClient(request: { _, _ in requested = true; return self.bytes })
        await expectFailure { try await client.install(self.skill(id: "fixture\n")) { _ in XCTFail("Must not import") } }
        XCTAssertFalse(requested)
    }
    func testDigestMismatchAndUppercaseDigestNeverImport() async {
        let client = SkillCatalogClient(request: { _, _ in self.bytes })
        for digest in ["bad", skill().sha256.uppercased()] {
            await expectFailure { try await client.install(self.skill(digest: digest)) { _ in XCTFail("Must not import") } }
        }
    }
    func testImportTemporaryZipExistsDuringCallbackAndIsAlwaysRemoved() async throws {
        let client = SkillCatalogClient(request: { path, limit in
            XCTAssertEqual(path, "/fixture/download")
            XCTAssertEqual(limit, 20 * 1024 * 1024)
            return self.bytes
        })
        var temporary: URL?
        try await client.install(skill()) { url in
            temporary = url
            XCTAssertEqual(try Data(contentsOf: url), self.bytes)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(temporary).path))
        await expectFailure {
            try await client.install(self.skill()) { url in temporary = url; throw CocoaError(.fileReadCorruptFile) }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(temporary).path))
    }
    func testInjectedBodiesStillObeyLimits() async {
        let client = SkillCatalogClient(request: { _, limit in Data(repeating: 0, count: limit + 1) })
        await expectFailure { _ = try await client.load() }
        await expectFailure { try await client.install(self.skill()) { _ in XCTFail("Must not import") } }
    }
    func testMalformedJSONAndInvalidCatalogSlugFailLoad() async {
        for data in [Data("not JSON".utf8), Data(#"{"skills":[{"id":"UPPER","name":"x","description":"","compatibility":"","sha256":"x"}]}"#.utf8)] {
            await expectFailure { _ = try await SkillCatalogClient(request: { _, _ in data }).load() }
        }
    }
    func testHTTPFailureAndCancellationPropagateWithoutImport() async {
        await expectFailure {
            try await SkillCatalogClient(request: { _, _ in throw URLError(.badServerResponse) })
                .install(self.skill()) { _ in XCTFail("Must not import") }
        }
        do {
            try await SkillCatalogClient(request: { _, _ in throw CancellationError() })
                .install(skill()) { _ in XCTFail("Must not import") }
            XCTFail("Cancellation must propagate")
        } catch is CancellationError {} catch { XCTFail("Wrong error: \(error)") }
    }
    func testCancellationAfterTransportCannotReachImporter() async {
        let task = Task {
            try await SkillCatalogClient(request: { _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return self.bytes
            }).install(skill()) { _ in XCTFail("Cancelled task must not import") }
        }
        do { try await task.value; XCTFail("Cancellation must propagate") }
        catch is CancellationError {} catch { XCTFail("Wrong error: \(error)") }
    }

    func testCatalogDecodesActualDTO() async throws {
        let data = Data(#"{"skills":[{"id":"fixture","name":"Fixture","description":"Inert","compatibility":"Phone","sha256":"abc"}]}"#.utf8)
        let rows = try await SkillCatalogClient(request: { path, limit in
            XCTAssertEqual(path, "")
            XCTAssertEqual(limit, 2 * 1024 * 1024)
            return data
        }).load()
        XCTAssertEqual(rows.first?.id, "fixture")
        XCTAssertEqual(rows.first?.compatibility, "Phone")
    }
}
