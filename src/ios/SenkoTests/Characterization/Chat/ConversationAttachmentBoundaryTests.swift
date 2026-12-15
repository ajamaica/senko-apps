import XCTest
import CryptoKit
@testable import Senko

@MainActor final class ConversationAttachmentBoundaryTests: XCTestCase {
    private func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func testQueuedAttachmentsMatrix() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var records: [[String: Any]] = []
        for count in [0, 1, 20, 22] {
            let input = root.appendingPathComponent("input-\(count)")
            let output = root.appendingPathComponent("output-\(count)")
            try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            var attachments: [InputAttachment] = []
            for index in 0..<count {
                let name = "image-\(index).png"
                let url = input.appendingPathComponent(name)
                try Data([0x89, 0x50, 0x4E, 0x47, UInt8(index)]).write(to: url)
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: url.path)
                attachments.append(InputAttachment(fileName: name, cacheURL: url, kind: .image))
            }
            let doc = input.appendingPathComponent("notes.pdf")
            try Data("document bytes".utf8).write(to: doc)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: doc.path)
            attachments.append(InputAttachment(fileName: "notes.pdf", cacheURL: doc, kind: .document))
            attachments.append(InputAttachment(fileName: "missing.png", cacheURL: input.appendingPathComponent("missing.png"), kind: .image))
            let (parts, metas) = AIChatViewModel().processAttachments(attachments, uploadsDir: output, nowStr: "2000-01-01T00:00:00Z")
            let images = parts.compactMap { part -> [String: Any]? in
                guard case .imageData(let bytes, let mime, let path) = part else { return nil }
                return ["hash": hash(bytes), "mime": mime, "path": path ?? ""]
            }
            let saved = try FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
                .map { url in ["name": url.lastPathComponent, "hash": hash(try Data(contentsOf: url))] }
            records.append(["count": count, "parts": AgentTranscript.parts(parts), "images": images,
                "metas": metas.map { ["path": $0.path, "size": $0.size] as [String: Any] }, "saved": saved])
        }
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        // Declared correction: reminders count copied images; the frozen original remains in the evidence directory.
        XCTAssertEqual(hash(bytes), "7351b13f9ed8669e53e5eb2136a0c5b5348474927116a1ec7ae6e4ea10a2cbf8")
        XCTAssertEqual(records.count, 4)
    }

    func testPlaceholderOrderRemovalAndFailure() throws {
        let vm = AIChatViewModel()
        let ids = vm.addLoadingPlaceholders(kinds: [.image, .video, .image])
        XCTAssertEqual(ids.count, 3)
        XCTAssertTrue(vm.hasLoadingAttachments)
        vm.finalizeImagePlaceholder(id: ids[2], data: Data([0x89, 0x50, 0x4E, 0x47]), fileExtension: "PNG", originalDate: nil)
        defer { AIChatViewModel.cleanupAttachmentFiles(vm.attachments.filter { $0.loadState == .ready }) }
        XCTAssertEqual(vm.attachments.map(\.id), ids)
        XCTAssertEqual(vm.attachments.map(\.loadState), [.loading, .loading, .ready])
        XCTAssertEqual(vm.attachments[2].cacheURL.pathExtension, "png")
        XCTAssertEqual(try Data(contentsOf: vm.attachments[2].cacheURL), Data([0x89, 0x50, 0x4E, 0x47]))
        vm.markPlaceholderFailed(id: ids[0])
        XCTAssertEqual(vm.attachments.map(\.loadState), [.failed, .loading, .ready])
        vm.attachments.removeAll { $0.id == ids[1] }
        vm.finalizeVideoPlaceholder(id: ids[1], from: URL(fileURLWithPath: "/missing-fixture.mov"), originalDate: nil)
        XCTAssertEqual(vm.attachments.map(\.id), [ids[0], ids[2]])
        XCTAssertFalse(vm.hasLoadingAttachments)
    }

    func testUniqueNameCollisionAndMissingUpload() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["report.pdf", "report_1.pdf", "report_2.pdf"] { try Data().write(to: folder.appendingPathComponent(name)) }
        XCTAssertEqual(AIChatViewModel.uniqueFileName(for: "report.pdf", in: folder), "report_3.pdf")
        let missing = InputAttachment(fileName: "missing", cacheURL: folder.appendingPathComponent("missing"), kind: .document)
        XCTAssertNil(AIChatViewModel.upload(missing, index: 0, to: folder, fallbackDate: Date(timeIntervalSince1970: 100), tag: "fixture"))
    }

    func testDataImportReorderClearAndCleanup() throws {
        let vm = AIChatViewModel()
        let image = Data([0x89, 0x50, 0x4E, 0x47, 7, 8])
        vm.addDataAttachment(data: image, fileName: "photo.unknown")
        vm.addDataAttachment(data: Data("notes".utf8), fileName: "notes.txt")
        let imported = vm.attachments
        defer { AIChatViewModel.cleanupAttachmentFiles(imported) }
        XCTAssertEqual(imported.count, 2)
        guard imported.count == 2 else { return }
        XCTAssertTrue(imported[0].kind == .image)
        XCTAssertEqual(imported[0].cacheURL.pathExtension, "png")
        XCTAssertEqual(try Data(contentsOf: imported[0].cacheURL), image)
        XCTAssertTrue(imported[1].kind == .document)
        XCTAssertEqual(try Data(contentsOf: imported[1].cacheURL), Data("notes".utf8))
        vm.moveAttachment(fromID: imported[0].id, toID: imported[1].id)
        XCTAssertEqual(vm.attachments.map(\.id), [imported[1].id, imported[0].id])
        vm.clearAttachments()
        XCTAssertTrue(vm.attachments.isEmpty)
        XCTAssertTrue(imported.allSatisfy { FileManager.default.fileExists(atPath: $0.cacheURL.path) })
        AIChatViewModel.cleanupAttachmentFiles(imported)
        XCTAssertTrue(imported.allSatisfy { !FileManager.default.fileExists(atPath: $0.cacheURL.path) })
    }

    func testUploadAndImportMetadataBoundary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("cached.dat")
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 7, 8])
        let date = Date(timeIntervalSince1970: 123456789)
        try bytes.write(to: source)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: source.path)
        let output = root.appendingPathComponent("uploads")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let attachment = InputAttachment(fileName: "shown name.PNG", cacheURL: source, kind: .image)
        var records: [[String: Any]] = []
        for index in 0..<2 {
            let uploaded = try XCTUnwrap(AIChatViewModel.upload(attachment, index: index, to: output,
                fallbackDate: Date(timeIntervalSince1970: 1), tag: "fixture"))
            records.append(["label": "upload-\(index)", "path": uploaded.meta.path,
                "size": uploaded.meta.size, "modified": uploaded.meta.modified.timeIntervalSince1970,
                "image": uploaded.imageData.map(hash) ?? "nil"])
        }
        let vm = AIChatViewModel()
        vm.addFileAttachment(from: source, originalDate: date)
        let ids = vm.addLoadingPlaceholders(kinds: [.image])
        vm.finalizeImagePlaceholder(id: ids[0], data: bytes, fileExtension: nil, originalDate: date)
        defer { AIChatViewModel.cleanupAttachmentFiles(vm.attachments) }
        for (index, item) in vm.attachments.enumerated() {
            let attrs = try FileManager.default.attributesOfItem(atPath: item.cacheURL.path)
            records.append(["label": "import-\(index)", "extension": item.cacheURL.pathExtension,
                "image": item.kind == .image, "ready": item.loadState == .ready,
                "bytes": hash(try Data(contentsOf: item.cacheURL)),
                "modifiedMatches": (attrs[.modificationDate] as? Date) == date,
                "createdMatches": (attrs[.creationDate] as? Date) == date])
        }
        let data = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        XCTAssertEqual(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), "dd4d164d6584a8965c74258323d19a1cdbbf93a3756a940cbe1dd67b8ab9707d")
        XCTAssertEqual(records.count, 4)
    }

    func testMissingImageDoesNotAdvertiseSavedFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let missing = InputAttachment(fileName: "missing.png", cacheURL: root.appendingPathComponent("missing.png"), kind: .image)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.cacheURL.path))
        let queued = AIChatViewModel().processAttachments([missing], uploadsDir: root, nowStr: "2000-01-01T00:00:00Z")
        XCTAssertTrue(queued.metas.isEmpty)
        let queuedClaim = AgentTranscript.parts(queued.parts).contains("are saved to disk")

        let harness = AgentLoopHarness()
        await harness.start()
        harness.vm.kernelStatus = .booted
        harness.vm.inputText = "Please answer this request"
        harness.vm.attachments = [missing]
        harness.provider.script(.reply([.textDelta("Answer"), .done(stopReason: .endTurn)]))
        harness.vm.send()
        let finished = await harness.waitUntil(timeout: 20) { !harness.vm.isProcessing }
        XCTAssertTrue(finished)
        XCTAssertFalse(harness.provider.requests.isEmpty)
        let sentClaim = harness.provider.requests.flatMap(\.messages).contains { AgentTranscript.parts($0.parts).contains("are saved to disk") }
        await harness.stop()
        print("MISSING_IMAGE_SAVED_CLAIMS queued=\(queuedClaim) sent=\(sentClaim)")
        XCTAssertEqual([queuedClaim, sentClaim], [false, false])
    }
}
