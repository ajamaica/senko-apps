import AppIntents
import XCTest
@testable import Senko

/// Runs the suite entities and the file intents for real: every query answers, and a folder made, renamed
/// and moved through the intents ends up where it should, inside the shared folder.
final class SenkoSuiteSiriTests: XCTestCase {
    func testEveryQueryAnswers() async throws {
        _ = try await SenkoDocumentEntityQuery().suggestedEntities()
        let documenttes = try await SenkoDocumentTemplateEntityQuery().suggestedEntities()
        XCTAssertFalse(documenttes.isEmpty)
        _ = try await SenkoSpreadsheetEntityQuery().suggestedEntities()
        let spreadshees = try await SenkoSpreadsheetTemplateEntityQuery().suggestedEntities()
        XCTAssertFalse(spreadshees.isEmpty)
        _ = try await SenkoSheetEntityQuery().entities(for: ["missing.xlsx/Sheet1"])
        _ = try await SenkoPresentationEntityQuery().suggestedEntities()
        let presentatis = try await SenkoPresentationTemplateEntityQuery().suggestedEntities()
        XCTAssertFalse(presentatis.isEmpty)
        _ = try await SenkoSlideEntityQuery().entities(for: ["not-a-deck/1"])
        _ = try await SenkoPhotoEntityQuery().suggestedEntities()
        _ = try await SenkoFileEntityQuery().suggestedEntities()
        _ = try await SenkoBrowserTabEntityQuery().suggestedEntities()
        _ = try await SenkoBrowserBookmarkEntityQuery().suggestedEntities()
        _ = try await SenkoConversationEntity.SenkoConversationEntityQuery().suggestedEntities()
        let none = try await SenkoMessageEntity.SenkoMessageEntityQuery().entities(for: ["no-session#no-message", "junk"])
        XCTAssertTrue(none.isEmpty)
    }

    func testFilesOutsideTheSharedFolderAreNotEntities() {
        XCTAssertNil(SenkoFileEntity(url: FileManager.default.temporaryDirectory))
        XCTAssertNil(SenkoFileEntity(url: SenkoFileSiri.root.appendingPathComponent("..")))
        XCTAssertNil(SenkoFileEntity(url: URL(string: "https://example.com/a")!))
        XCTAssertThrowsError(try SenkoFileSiri.validName("a/b"))
        XCTAssertThrowsError(try SenkoFileSiri.validName(".."))
        XCTAssertThrowsError(try SenkoFileSiri.validName("  "))
    }

    func testFolderMadeRenamedAndMovedThroughTheIntents() async throws {
        let locked = await MainActor.run { SessionLockStore.shared.appLockEnabled }
        try XCTSkipIf(locked, "App Lock is on in this host")
        let root = SenkoFileSiri.root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let tag = "siri-test-\(UUID().uuidString.prefix(8))"
        let made = root.appendingPathComponent(tag), renamed = root.appendingPathComponent(tag + "-b")
        let inner = root.appendingPathComponent(tag + "-inner")
        defer { for url in [made, renamed, inner] { try? FileManager.default.removeItem(at: url) } }
        let shared = try XCTUnwrap(SenkoFileEntity(url: root))

        var create = SenkoCreateFolderIntent()
        create.target = shared
        create.fileName = tag
        let created = try await create.perform().value
        let folder = try XCTUnwrap(created)
        XCTAssertTrue(folder.isDirectory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: made.path))

        // The same name again must not overwrite.
        var again = SenkoCreateFolderIntent()
        again.target = shared
        again.fileName = tag
        do { _ = try await again.perform(); XCTFail("made the same folder twice") } catch {}

        var rename = SenkoRenameFileIntent()
        rename.target = folder
        rename.newName = tag + "-b"
        _ = try await rename.perform()
        XCTAssertFalse(FileManager.default.fileExists(atPath: made.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))

        var escape = SenkoRenameFileIntent()
        escape.target = try XCTUnwrap(SenkoFileEntity(url: renamed))
        escape.newName = "../" + tag
        do { _ = try await escape.perform(); XCTFail("renamed out of the shared folder") } catch {}

        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: false)
        var move = SenkoMoveFilesIntent()
        move.entities = [try XCTUnwrap(SenkoFileEntity(url: inner))]
        move.destinationFolder = try XCTUnwrap(SenkoFileEntity(url: renamed))
        _ = try await move.perform()
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.appendingPathComponent(tag + "-inner").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: inner.path))
    }
}
