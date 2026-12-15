import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Senko

@MainActor
final class ChatComposerFilePasteTests: XCTestCase {
    private var savedPasteboard: [[String: Any]] = []
    private var cleanup: [URL] = []

    override func setUp() async throws {
        savedPasteboard = UIPasteboard.general.items
        UIPasteboard.general.items = []
    }

    override func tearDown() async throws {
        UIPasteboard.general.items = savedPasteboard
        cleanup.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    private func waitFor(_ predicate: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !predicate(), Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func imageData() throws -> Data {
        try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in
            UIColor.blue.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }.pngData())
    }

    func testCommonFileTypesOfferPasteWithoutAFileURL() throws {
        let view = PastableUITextView()
        for ext in ["pdf", "docx", "xlsx", "pptx", "zip", "m4a", "mp4"] {
            let type = try XCTUnwrap(UTType(filenameExtension: ext), ext)
            UIPasteboard.general.items = [[type.identifier: Data("file bytes".utf8)]]
            XCTAssertTrue(view.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil), ext)
        }
        UIPasteboard.general.items = []
        XCTAssertFalse(ComposerPasteboard.hasSomethingToPaste)
    }

    func testPDFBytesPasteAsAnAttachmentBeforeItsPreviewOrExtractedText() async throws {
        let bytes = Data("%PDF-1.7\noriginal document\n%%EOF".utf8)
        UIPasteboard.general.items = [[UTType.png.identifier: try imageData(), UTType.pdf.identifier: bytes,
                                      UTType.utf8PlainText.identifier: "extracted preview"]]
        let view = PastableUITextView()
        var files: [URL] = []; var images = 0
        view.onPasteFile = { files.append($0); self.cleanup.append($0) }
        view.onPasteImage = { _ in images += 1 }
        view.paste(nil)
        await waitFor { !files.isEmpty }
        let copy = try XCTUnwrap(files.first)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(copy.pathExtension, "pdf")
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertEqual(images, 0, "the document's thumbnail is not a second attachment")
        XCTAssertTrue(view.text.isEmpty)
    }

    func testMultipleCopiedDocumentsAndAnImageAreAllImported() async throws {
        let pdf = Data("%PDF-file".utf8), zip = Data([0x50, 0x4b, 0x03, 0x04])
        UIPasteboard.general.items = [[UTType.pdf.identifier: pdf], [UTType.zip.identifier: zip], [UTType.png.identifier: try imageData()]]
        let view = PastableUITextView()
        var files: [URL] = []; var images = 0
        view.onPasteFile = { files.append($0); self.cleanup.append($0) }
        view.onPasteImage = { _ in images += 1 }
        view.paste(nil)
        await waitFor { files.count == 2 && images == 1 }
        XCTAssertEqual(files.count, 2)
        XCTAssertEqual(images, 1)
        let byExtension = Dictionary(uniqueKeysWithValues: files.map { ($0.pathExtension, $0) })
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(byExtension["pdf"])), pdf)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(byExtension["zip"])), zip)
    }

    nonisolated private static func provider(for source: URL, type: UTType, name: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = name
        provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { done in
            done(source, false, nil)
            return nil
        }
        return provider
    }

    func testDocumentProviderKeepsItsNameAndOutlivesTheSource() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("paste-source-\(UUID()).tmp")
        let bytes = Data("document bytes".utf8)
        try bytes.write(to: source); cleanup.append(source)
        UIPasteboard.general.itemProviders = [Self.provider(for: source, type: .pdf, name: "Quarterly report")]
        let view = PastableUITextView()
        var files: [URL] = []
        view.onPasteFile = { files.append($0); self.cleanup.append($0) }
        view.paste(nil)
        await waitFor { !files.isEmpty }
        let copy = try XCTUnwrap(files.first)
        XCTAssertTrue(copy.lastPathComponent.hasSuffix("_Quarterly report.pdf"), copy.lastPathComponent)
        XCTAssertNotEqual(copy, source)
        try FileManager.default.removeItem(at: source)
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
    }

    nonisolated private static func inaccessibleURLProvider(_ source: URL, bytes: Data) -> NSItemProvider {
        let provider = NSItemProvider(object: source as NSURL)
        provider.suggestedName = "copied.pdf"
        provider.registerDataRepresentation(forTypeIdentifier: UTType.pdf.identifier, visibility: .all) { done in
            done(bytes, nil)
            return nil
        }
        return provider
    }

    func testInaccessibleFileURLFallsBackToTheProvidersDocumentBytes() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID()).pdf")
        let bytes = Data("%PDF-original bytes".utf8)
        let provider = Self.inaccessibleURLProvider(source, bytes: bytes)
        let view = PastableUITextView()
        var files: [URL] = []
        view.onPasteFile = { files.append($0); self.cleanup.append($0) }
        // Exercise a provider that offers independent bytes even after its file URL has expired.
        // The other cases go through UIPasteboard, which can resolve URL providers before publishing them.
        view.importPastedFile(provider)
        await waitFor { !files.isEmpty }
        let copy = try XCTUnwrap(files.first)
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertTrue(copy.lastPathComponent.hasSuffix("_copied.pdf"), copy.lastPathComponent)
    }

    func testNamedTextFilesAreFilesWhileCopiedRichTextAndLinksRemainText() {
        XCTAssertEqual(ComposerPasteAttachment.typeIdentifier(in: [UTType.utf8PlainText.identifier], suggestedName: "notes.txt"), UTType.utf8PlainText.identifier)
        for type in [UTType.utf8PlainText, .html, .rtf, .rtfd, .flatRTFD, .webArchive, .url] {
            XCTAssertNil(ComposerPasteAttachment.typeIdentifier(in: [type.identifier, UTType.data.identifier]), type.identifier)
        }
        XCTAssertNil(ComposerPasteAttachment.typeIdentifier(in: [UTType.png.identifier, UTType.data.identifier]))
        XCTAssertEqual(ComposerPasteAttachment.fileName("report", type: UTType.pdf.identifier), "report.pdf")
        XCTAssertEqual(ComposerPasteAttachment.fileName("report.pdf", type: UTType.pdf.identifier), "report.pdf")
    }

    func testCopiedNamedTextDocumentIsAttachedRatherThanTyped() async throws {
        let provider = NSItemProvider(object: "file body" as NSString)
        provider.suggestedName = "notes.txt"
        UIPasteboard.general.itemProviders = [provider]
        let view = PastableUITextView()
        var files: [URL] = []
        view.onPasteFile = { files.append($0); self.cleanup.append($0) }
        view.paste(nil)
        await waitFor { !files.isEmpty }
        let copy = try XCTUnwrap(files.first)
        XCTAssertTrue(copy.lastPathComponent.hasSuffix("_notes.txt"), copy.lastPathComponent)
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "file body")
        XCTAssertTrue(view.text.isEmpty)
    }

    func testUnknownBinaryDataPastesAsAFile() async throws {
        let bytes = Data([0, 255, 128, 42])
        UIPasteboard.general.items = [[UTType.data.identifier: bytes]]
        let view = PastableUITextView()
        var files: [URL] = []
        view.onPasteFile = { files.append($0); self.cleanup.append($0) }
        view.paste(nil)
        await waitFor { !files.isEmpty }
        let copy = try XCTUnwrap(files.first)
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        XCTAssertFalse(copy.pathExtension.isEmpty)
    }
}
