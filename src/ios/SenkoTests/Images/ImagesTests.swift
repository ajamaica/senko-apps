import XCTest
import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import SwiftUI
import UIKit
@testable import Senko

@MainActor
final class ImagesTests: XCTestCase {
    private let fixturePNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAAD0lEQVR4nGP4z8DwHwgbABB5A359Y87XAAAAAElFTkSuQmCC")!
    private func temporaryStore() throws -> ImagesStore {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return ImagesStore(root: root)
    }
    private func record(_ store: ImagesStore, title: String = "Same Name") -> ImagesStore.Record {
        .init(id: ImagesProjectID(), title: title, modified: Date(), native: Data([1, 2, 3]), thumbnail: Data())
    }
    private func file(_ store: ImagesStore, _ id: ImagesProjectID) -> URL {
        store.root.appendingPathComponent(id.rawValue.uuidString + ".pcraft")
    }

    func testAgentInspectDropsCanvasOnlyOverlayKeys() {
        let document: [String:Any] = ["revision":3, "hasSelection":true,
            "selectionOutline":[[8.0, 8.0, 24.0, 8.0, 8.0, 8.0]],
            "layerBounds":[["id":2, "bounds":[0, 0, 10, 10], "locked":false]]]
        let agent = ImagesCoordinator.agentDocument(document)
        XCTAssertNil(agent["selectionOutline"])
        XCTAssertNil(agent["layerBounds"])
        XCTAssertEqual(agent["revision"] as? Int, 3)
        XCTAssertEqual(agent["hasSelection"] as? Bool, true)
    }

    func testContainerAnchoredStoreCreatesMissingDirectoriesAndReopens() throws {
        let container = try temporaryStore().root
        let root = container.appendingPathComponent("SenkoFileProvider/shared/Images")
        let store = ImagesStore(root: root, trustedContainer: container)
        XCTAssertTrue(try store.list().projects.isEmpty)
        let item = record(store)
        try store.write(item)
        let reopened = ImagesStore(root: root, trustedContainer: container)
        XCTAssertEqual(try reopened.load(item.id).native, item.native)
        XCTAssertEqual(try reopened.list().projects.map(\.id), [item.id])
        try reopened.delete(item.id)
        XCTAssertTrue(try reopened.list().projects.isEmpty)
    }

    func testContainerAnchorStillRejectsEscapesAndLinkedChildren() throws {
        let container = try temporaryStore().root, outside = try temporaryStore()
        let linked = container.appendingPathComponent("shared")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: outside.root)
        XCTAssertThrowsError(try ImagesStore(root: linked.appendingPathComponent("Images"), trustedContainer: container).list())
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.root.appendingPathComponent("Images").path))
        XCTAssertThrowsError(try ImagesStore(root: outside.root, trustedContainer: container).list())
        let sibling = URL(fileURLWithPath: container.path + "-sibling")
        XCTAssertThrowsError(try ImagesStore(root: sibling, trustedContainer: container).list())
        let traversal = try XCTUnwrap(URL(string: container.absoluteString + "/../escape"))
        XCTAssertThrowsError(try ImagesStore(root: traversal, trustedContainer: container).list())
    }

    func testPickedFileImportsThroughProviderAliasAndHardLinkAndReopens() async throws {
        let sources = try temporaryStore(), store = try temporaryStore()
        let original = sources.root.appendingPathComponent("original.png")
        try fixturePNG.write(to:original)
        let providerCopy = sources.root.appendingPathComponent("Selected.png")
        try FileManager.default.linkItem(at:original, to:providerCopy)
        let alias = store.root.appendingPathComponent("provider")
        try FileManager.default.createSymbolicLink(at:alias, withDestinationURL:sources.root)
        let picked = alias.appendingPathComponent("Selected.png")
        // Reproduce both conditions rejected by the old picker path, and keep
        // rejecting them for agent paths and canonical project storage.
        XCTAssertThrowsError(try ImagesStore.readSource(picked))
        XCTAssertThrowsError(try ImagesStore.readSource(providerCopy))
        let coordinator = ImagesCoordinator(store:store), owner = UUID()
        let imported = try await coordinator.importPickedFile(from:picked, owner:owner)
        XCTAssertEqual(imported.title,"Selected")
        XCTAssertEqual(imported.rgba,Data([255,0,0,255,0,255,0,128]))
        let edited = try await coordinator.apply(.flipHorizontal, expected:imported.version)
        try await coordinator.close(imported.version.project, owner:owner)
        let reopened = try await coordinator.open(imported.version.project, owner:owner)
        XCTAssertEqual(reopened.rgba,edited.rgba)
        let model = ImagesEditorModel(snapshot:reopened, owner:owner, coordinator:coordinator)
        let layerCount = reopened.document?.flattenedLayers.count
        await model.addImage(from:picked)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.document?.flattenedLayers.count,(layerCount ?? 0) + 1)
        XCTAssertEqual(try Data(contentsOf:original),fixturePNG)
        try await coordinator.close(imported.version.project, owner:owner)
    }

    func testPhotoDataUsesActualEncodingAndOpensInEngine() async throws {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(fixturePNG as CFData,nil))
        let cgImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source,0,nil))
        let jpeg = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(jpeg,UTType.jpeg.identifier as CFString,1,nil))
        CGImageDestinationAddImage(destination,cgImage,nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        for (bytes, extensionName) in [(fixturePNG,"png"),(jpeg as Data,"jpeg")] {
            let photo = try ImagesImportedImage.decodePhoto(bytes)
            XCTAssertEqual(photo.name,"Photo.\(extensionName)")
            XCTAssertEqual(photo.bytes,bytes)
            let imported = try await coordinator.importImage(photo, owner:owner)
            XCTAssertEqual(imported.width,2)
            XCTAssertEqual(imported.height,1)
            try await coordinator.close(imported.version.project, owner:owner)
        }
        XCTAssertThrowsError(try ImagesImportedImage.decodePhoto(Data("not an image".utf8)))
    }

    func testPhotosAboveTheWorkingBudgetAreScaledToFitAndOpenInEngine() async throws {
        XCTAssertNil(ImagesImportedImage.fittedLongEdge(width:6000, height:4000))
        // A 24.5 MP camera frame (6048×4046) was refused by the engine.
        let context = try XCTUnwrap(CGContext(data:nil, width:6048, height:4046, bitsPerComponent:8, bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(), bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red:0.2, green:0.4, blue:0.8, alpha:1)
        context.fill(CGRect(x:0, y:0, width:6048, height:4046))
        let jpeg = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(jpeg,UTType.jpeg.identifier as CFString,1,nil))
        CGImageDestinationAddImage(destination,try XCTUnwrap(context.makeImage()),nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let photo = try ImagesImportedImage.decodePhoto(jpeg as Data)
        XCTAssertEqual(photo.name,"Photo.jpg")
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let imported = try await coordinator.importImage(photo, owner:owner)
        XCTAssertLessThanOrEqual(imported.width * imported.height, ImagesImportedImage.maximumPixels)
        XCTAssertEqual(Double(imported.width) / Double(imported.height), 6048.0 / 4046.0, accuracy:0.01)
        XCTAssertGreaterThan(imported.width, 5900)
        try await coordinator.close(imported.version.project, owner:owner)
        // Edges past 16384 px are scaled even when the pixel count is small.
        XCTAssertEqual(ImagesImportedImage.fittedLongEdge(width:20_000, height:10), 16_383)
    }

    func testPickedFileRejectsDirectoriesMissingAndOversizedFiles() throws {
        let sources = try temporaryStore()
        XCTAssertThrowsError(try ImagesImportedImage.readPickedFile(sources.root))
        XCTAssertThrowsError(try ImagesImportedImage.readPickedFile(sources.root.appendingPathComponent("missing.png")))
        let large = sources.root.appendingPathComponent("large.png")
        XCTAssertTrue(FileManager.default.createFile(atPath:large.path,contents:nil))
        let handle = try FileHandle(forWritingTo:large)
        try handle.truncate(atOffset:128 * 1024 * 1024 + 1)
        try handle.close()
        XCTAssertThrowsError(try ImagesImportedImage.readPickedFile(large)) { error in
            XCTAssertEqual((error as? PhotoCraftSession.BridgeError)?.message,"This photo is too large to import.")
        }
    }

    func testPathAndTransformControlsUseNativeHistoryAndRejectAgentStaleDrafts() async throws {
        let store = try temporaryStore(), coordinator = ImagesCoordinator(store:store), owner = UUID()
        let initial = try await coordinator.create(title:"Paths",width:32,height:24,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.openTool(.paths)
        for point in [CGPoint(x:4,y:4),CGPoint(x:12,y:4),CGPoint(x:4,y:12)] {
            await model.pathGesture(from:point,to:point,path:model.vectorPath,hit:nil,expected:model.snapshot.version)
            XCTAssertNil(model.error)
        }
        var path = model.vectorPath;path.path.subpaths[0].closed = true
        await model.replacePath(path)
        await model.createPathShape()
        XCTAssertNil(model.error)
        let before = model.snapshot.rgba
        model.openTool(.move)
        let target = try XCTUnwrap(model.transformTarget)
        let version = model.snapshot.version
        await model.transform([1,0,0,1,4,0],target:target,expected:version)
        XCTAssertNil(model.error);XCTAssertNotEqual(model.snapshot.rgba,before)
        await model.apply(.undo)
        XCTAssertEqual(model.snapshot.rgba,before)
        let live = model.snapshot
        let agentVersion = try await coordinator.agentVersion(live.version.project)
        let agent = try await coordinator.agentEdit(live.version.project,revision:live.version.revision,
            commands:[.init(id:"edit.transform",params:["matrix":.array([1,0,0,1,0,4].map{.number(Double($0))})])],version:agentVersion)
        model.receive(agent)
        await model.transform([1,0,0,1,4,0],target:target,expected:live.version)
        XCTAssertNotNil(model.error)
        let unchanged = try await coordinator.current(live.version.project)
        XCTAssertEqual(unchanged.version,agent.version);XCTAssertEqual(unchanged.rgba,agent.rgba)
        try await coordinator.close(live.version.project,owner:owner)
    }

    func testTextAndResizeDraftsPreserveStylePositionAndRejectStaleTargets() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()),owner = UUID()
        let initial = try await coordinator.create(title:"Drafts",width:64,height:48,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        await model.run("type.create",["text":.string("Before"),"size":.number(7),"x":.number(8),"y":.number(20),"color":.string("#33669980")])
        XCTAssertNil(model.error)
        let priorBytes = try await coordinator.inspectJSON(initial.version.project)
        let prior = try JSONSerialization.jsonObject(with:priorBytes) as! [String:Any]
        let originalPixels = model.snapshot.rgba
        model.openTool(.text);XCTAssertEqual(model.text,"Before");XCTAssertEqual(model.textSize,7)
        model.text = "After";await model.commitText();XCTAssertNil(model.error)
        let nextBytes = try await coordinator.inspectJSON(initial.version.project)
        let next = try JSONSerialization.jsonObject(with:nextBytes) as! [String:Any]
        let beforeText = (prior["layers"] as! [[String:Any]])[0]["text"] as! NSDictionary
        let afterText = (next["layers"] as! [[String:Any]])[0]["text"] as! NSDictionary
        for key in beforeText.allKeys.compactMap({$0 as? String}) where key != "text" {XCTAssertEqual(beforeText[key] as? NSObject,afterText[key] as? NSObject,key)}
        model.text = "Before";await model.commitText();XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.rgba,originalPixels,"Text round trip changed position or appearance")
        model.openTool(.image)
        let change = try await coordinator.apply(.flipHorizontal,expected:model.snapshot.version)
        model.receive(change);XCTAssertEqual(model.snapshot.width,64)
        await model.resize(width:0,height:12);XCTAssertNotNil(model.error)
        let unchanged = try await coordinator.current(initial.version.project)
        XCTAssertEqual(unchanged.version,change.version);XCTAssertEqual(unchanged.width,64)
        try await coordinator.close(initial.version.project,owner:owner)
    }

    func testFailedSaveCancelsAgentTransactionAndRetainsManualUnsavedPixels() async throws {
        let store = try temporaryStore(),owner = UUID(),seed = ImagesCoordinator(store:store)
        let first = try await seed.importPNG(fixturePNG,title:"Storage failure",owner:owner)
        try await seed.close(first.version.project,owner:owner)
        let persisted = try store.load(first.version.project).native
        var broken = store;broken.fault = .beforeReplace
        let worker = ImagesCoordinator(store:broken)
        let opened = try await worker.open(first.version.project,owner:owner)
        let version = try await worker.agentVersion(first.version.project)
        do {
            _ = try await worker.agentEdit(first.version.project,revision:opened.version.revision,
                commands:[.init(id:"image.adjustments.invert",params:[:])],version:version)
            XCTFail("Agent edit survived a failed replacement")
        } catch {}
        let unchanged = try await worker.current(first.version.project)
        XCTAssertEqual(unchanged.version,opened.version);XCTAssertEqual(unchanged.rgba,opened.rgba)
        XCTAssertEqual(try store.load(first.version.project).native,persisted)
        let manual = try await worker.apply(.invert,expected:opened.version)
        do {_ = try await worker.save(expected:manual.version);XCTFail("Save succeeded") } catch {}
        do {try await worker.close(first.version.project,owner:owner);XCTFail("Close discarded failed save") } catch {}
        let retained = try await worker.current(first.version.project)
        XCTAssertEqual(retained.version,manual.version);XCTAssertEqual(retained.rgba,manual.rgba)
        XCTAssertFalse(retained.isSaved);XCTAssertEqual(try store.load(first.version.project).native,persisted)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath:store.root.path).contains{$0.hasSuffix(".tmp")})
        try await worker.close(first.version.project,owner:owner,saving:false)
    }

    func testNativeQuickMaskAndBrushControlsKeepCompositeAndUndoCorrect() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()),owner = UUID()
        let initial = try await coordinator.create(title:"Brush",width:64,height:64,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.brushSize = 16; model.brushOpacity = 0.25; model.brushColor = .red
        await model.stroke([CGPoint(x:16,y:32),CGPoint(x:48,y:32)])
        XCTAssertNil(model.error)
        let painted = model.snapshot
        let offset = (32 * 64 + 32) * 4
        XCTAssertEqual(Double(painted.rgba[offset+3]),64,accuracy:1)
        await model.apply(.undo)
        XCTAssertEqual(model.snapshot.rgba,initial.rgba)
        await model.run("edit.fill",["color":.string("#0000ff")])
        let original = model.snapshot.rgba
        await model.run("select.rect",["x":.number(0),"y":.number(0),"width":.number(32),"height":.number(64)])
        await model.run("select.editInQuickMaskMode",["on":.bool(true)])
        XCTAssertEqual(model.snapshot.document?.quickMask,true)
        XCTAssertEqual(Array(model.snapshot.rgba[32*4..<33*4]),[128,0,128,255])
        let png = try await coordinator.exportPNG(initial.version.project)
        let exported = try PhotoCraftSession(bytes:png)
        defer { try? exported.close() }
        XCTAssertEqual(try exported.preview().bytes,original)
        await model.run("select.editInQuickMaskMode",["on":.bool(false)])
        XCTAssertEqual(model.snapshot.document?.selectionBounds,[0,0,32,64])
        try await coordinator.close(initial.version.project,owner:owner)
    }

    func testSampleColorReturnsPaintedPixel() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()),owner = UUID()
        let initial = try await coordinator.create(title:"Sample",width:64,height:64,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.brushSize = 16; model.brushOpacity = 1; model.brushColor = Color(red:1,green:0,blue:0)
        await model.stroke([CGPoint(x:16,y:32),CGPoint(x:48,y:32)])
        XCTAssertNil(model.error)
        let sampled = await model.sampleColor(at:CGPoint(x:32,y:32))
        let color = try XCTUnwrap(sampled)
        var r:CGFloat = 0,g:CGFloat = 0,b:CGFloat = 0,a:CGFloat = 0
        UIColor(color).getRed(&r,green:&g,blue:&b,alpha:&a)
        XCTAssertEqual(r*255,255,accuracy:2);XCTAssertEqual(g*255,0,accuracy:2)
        XCTAssertEqual(b*255,0,accuracy:2);XCTAssertEqual(a*255,255,accuracy:2)
        XCTAssertNil(model.error)
        // Off the stroke the transparent canvas samples transparent.
        let offStroke = await model.sampleColor(at:CGPoint(x:4,y:4))
        let empty = try XCTUnwrap(offStroke)
        UIColor(empty).getRed(&r,green:&g,blue:&b,alpha:&a)
        XCTAssertEqual(a*255,0,accuracy:2)
        try await coordinator.close(initial.version.project,owner:owner)
    }

    func testSamplingKeepsTextDraftAndSavedState() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()),owner = UUID()
        let initial = try await coordinator.create(title:"Sample read",width:32,height:32,background:"white",owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for:.seconds(3600)) }
        model.openTool(.text)
        let version = model.snapshot.version, saved = model.snapshot.isSaved
        model.sampling = .text
        await model.pickSample(at:CGPoint(x:4,y:4))
        XCTAssertNil(model.error)
        XCTAssertNil(model.sampling)
        // Text's Apply stays enabled: the sample is not an edit.
        XCTAssertEqual(model.toolVersion,model.snapshot.version)
        XCTAssertEqual(model.snapshot.version,version)
        XCTAssertEqual(model.snapshot.isSaved,saved)
        var r:CGFloat = 0,g:CGFloat = 0,b:CGFloat = 0,a:CGFloat = 0
        UIColor(model.textColor).getRed(&r,green:&g,blue:&b,alpha:&a)
        XCTAssertEqual(r*255,255,accuracy:2);XCTAssertEqual(b*255,255,accuracy:2);XCTAssertEqual(a*255,255,accuracy:2)
        let current = try await coordinator.current(initial.version.project)
        XCTAssertEqual(current.version,version)
        try await coordinator.close(initial.version.project,owner:owner)
    }

    func testEllipseAndSubtractReachEngine() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()),owner = UUID()
        let initial = try await coordinator.create(title:"Marquee",width:64,height:64,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.selectEllipse = true; model.selectMode = "replace"
        await model.select(from:CGPoint(x:8,y:8),to:CGPoint(x:56,y:56))
        XCTAssertNil(model.error)
        let outline = try XCTUnwrap(model.snapshot.document?.selectionOutline)
        XCTAssertGreaterThan(outline.reduce(0) { $0 + $1.count / 2 },8)
        let before = try XCTUnwrap(model.snapshot.document?.selectionBounds)
        model.selectEllipse = false; model.selectMode = "subtract"
        await model.select(from:CGPoint(x:32,y:0),to:CGPoint(x:64,y:64))
        XCTAssertNil(model.error)
        let after = try XCTUnwrap(model.snapshot.document?.selectionBounds)
        XCTAssertLessThan(after[2],before[2])
        XCTAssertEqual(after[0],before[0])
        try await coordinator.close(initial.version.project,owner:owner)
    }

    /// Two filled layers on a transparent 64×64 canvas: A at (4,4)–(20,20) and B (top-most, active) at (40,40)–(56,56).
    private func twoLayerModel(_ title: String) async throws -> (ImagesEditorModel, ImagesCoordinator, UInt64, UInt64) {
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title:title,width:64,height:64,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for:.seconds(3600)) }
        let a = try XCTUnwrap(model.snapshot.document?.activeLayer)
        await model.run("select.rect",["x":.number(4),"y":.number(4),"width":.number(16),"height":.number(16)])
        await model.run("edit.fill",["color":.string("#ff0000")])
        await model.run("layer.new.layer")
        await model.run("select.rect",["x":.number(40),"y":.number(40),"width":.number(16),"height":.number(16)])
        await model.run("edit.fill",["color":.string("#0000ff")])
        await model.run("select.deselect")
        XCTAssertNil(model.error)
        let b = try XCTUnwrap(model.snapshot.document?.activeLayer)
        XCTAssertNotEqual(a,b)
        addTeardownBlock { try? await coordinator.close(initial.version.project,owner:owner) }
        return (model, coordinator, a, b)
    }
    private func bounds(_ model: ImagesEditorModel, _ layer: UInt64) -> [Double]? {
        model.snapshot.document?.layerBounds?.first { $0.id == layer }?.bounds
    }

    /// Move's Auto-Select: a tap picks the top-most layer with pixels there; a tap on transparent pixels keeps the layer.
    func testPickSelectsTopmostLayerAndIgnoresEmptyArea() async throws {
        let (model, _, a, b) = try await twoLayerModel("Pick")
        let picked = await model.pick(at:CGPoint(x:10,y:10))
        XCTAssertTrue(picked)
        XCTAssertEqual(model.snapshot.document?.activeLayer,a)
        let onB = await model.pick(at:CGPoint(x:48,y:48))
        XCTAssertTrue(onB)
        XCTAssertEqual(model.snapshot.document?.activeLayer,b)
        // Asking which layer is under the finger is a read: a tap on nothing, or on the selected layer, leaves the
        // image saved and its revision as it was.
        await model.save()
        XCTAssertTrue(model.snapshot.isSaved)
        let version = model.snapshot.version
        let empty = await model.pick(at:CGPoint(x:30,y:4))
        XCTAssertFalse(empty)
        XCTAssertEqual(model.snapshot.document?.activeLayer,b,"A tap on nothing keeps the layer")
        let again = await model.pick(at:CGPoint(x:48,y:48))
        XCTAssertTrue(again)
        XCTAssertEqual(model.snapshot.version,version)
        XCTAssertTrue(model.snapshot.isSaved)
        XCTAssertNil(model.error)
        // A locked Background under the finger is never picked: the empty layer above stays the one selected.
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let white = try await coordinator.create(title:"Locked",width:32,height:32,background:"white",owner:owner)
        let other = ImagesEditorModel(snapshot:white,owner:owner,coordinator:coordinator)
        let background = try XCTUnwrap(other.snapshot.document?.layerBounds?.first)
        XCTAssertEqual(background.background,true,"\(String(describing:other.snapshot.document?.layerBounds))")
        XCTAssertFalse(background.pickable)
        await other.run("layer.new.layer")
        let top = other.snapshot.document?.activeLayer
        let onBackground = await other.pick(at:CGPoint(x:16,y:16))
        XCTAssertFalse(onBackground)
        XCTAssertEqual(other.snapshot.document?.activeLayer,top)
        try await coordinator.close(white.version.project,owner:owner)
    }

    /// A layer `edit.transform` refuses — its own Lock Position, or a locked group around it: Move draws no handles, offers
    /// no transforms, and a drag, a scale or a Flip does nothing rather than failing after the fact.
    func testLockedLayerShowsNoHandlesAndRefusesMoves() async throws {
        let (model, _, _, b) = try await twoLayerModel("Locked move")
        model.openTool(.move)
        await model.run("layer.setProps",["layer":.number(Double(b)),"locks":.object(["position":.bool(true)])])
        XCTAssertNil(model.error)
        let target = try XCTUnwrap(model.transformTarget)
        XCTAssertTrue(model.moveLocked)
        XCTAssertFalse(model.canTransform)
        XCTAssertFalse(model.moveHandlesShown)
        let version = model.snapshot.version, history = model.snapshot.document?.history
        await model.finishMove(target,to:target.rect.offsetBy(dx:5,dy:0),angle:0)
        await model.finishMove(target,to:target.rect.insetBy(dx:-4,dy:-4),angle:0)
        XCTAssertNil(model.pending)
        await model.transformLayer(.flipHorizontal)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.version,version)
        XCTAssertEqual(model.snapshot.document?.history,history)
        // Unlocked, it moves again; inside a group locked in place it is locked once more.
        await model.run("layer.setProps",["layer":.number(Double(b)),"locks":.object(["position":.bool(false)])])
        XCTAssertTrue(model.moveHandlesShown)
        await model.run("layer.groupLayers",["layer":.number(Double(b))])
        let group = try XCTUnwrap(model.snapshot.document?.flattenedLayers.first { $0.kind == "Group" }?.id)
        await model.run("layer.setProps",["layer":.number(Double(group)),"locks":.object(["position":.bool(true)])])
        await model.run("layer.select",["layer":.number(Double(b))])
        XCTAssertNil(model.error)
        XCTAssertEqual(model.transformTarget?.layer,b)
        XCTAssertTrue(model.moveLocked,"The group's lock reaches the layer")
        XCTAssertFalse(model.moveHandlesShown)
    }

    /// A fresh photo's Background (position-locked) still moves: a transform turns it into a normal layer, as Photoshop
    /// does, so Move shows its handles and a drag commits as one step.
    func testBackgroundMovesAsOneStep() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title:"Background move",width:32,height:24,background:"white",owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        addTeardownBlock { try? await coordinator.close(initial.version.project,owner:owner) }
        model.openTool(.move)
        let target = try XCTUnwrap(model.transformTarget)
        XCTAssertFalse(model.moveLocked)
        XCTAssertTrue(model.moveHandlesShown)
        let history = model.snapshot.document?.history.count ?? 0
        await model.finishMove(target,to:target.rect.offsetBy(dx:6,dy:0),angle:0)
        XCTAssertNil(model.error)
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.snapshot.document?.history.count,history+1)
    }

    /// A translation-only Move drag commits on release, as one undo step.
    func testTranslateCommitsOnReleaseAsOneUndoStep() async throws {
        let (model, _, _, b) = try await twoLayerModel("Translate")
        model.openTool(.move)
        let target = try XCTUnwrap(model.transformTarget)
        XCTAssertEqual(target.layer,b)
        let before = try XCTUnwrap(bounds(model,b)), history = model.snapshot.document?.history.count ?? 0
        await model.finishMove(target,to:target.rect.offsetBy(dx:10,dy:0),angle:0)
        XCTAssertNil(model.error)
        XCTAssertNil(model.pending,"A move never waits for ✓")
        XCTAssertEqual(model.snapshot.document?.history.count,history+1)
        let after = try XCTUnwrap(bounds(model,b))
        XCTAssertEqual(after[0],before[0]+10,accuracy:0.5);XCTAssertEqual(after[2],before[2]+10,accuracy:0.5)
        XCTAssertEqual(after[1],before[1],accuracy:0.5)
        // A fractional drag lands on whole pixels: the content keeps its exact size (no resampling).
        let moved = try XCTUnwrap(model.transformTarget)
        await model.finishMove(moved,to:moved.rect.offsetBy(dx:3.4,dy:-2.6),angle:0)
        let whole = try XCTUnwrap(bounds(model,b))
        XCTAssertEqual(whole[0],after[0]+3);XCTAssertEqual(whole[1],after[1]-3)
        XCTAssertEqual(whole[2]-whole[0],after[2]-after[0]);XCTAssertEqual(whole[3]-whole[1],after[3]-after[1])
    }

    /// History › a row: what Undo drops (Move's pending transform, an armed eyedropper, Crop's unapplied frame) goes
    /// first, then one `senko.history.jump` lands on the step in one revision; the current row runs nothing.
    func testHistoryJumpDropsPendingAndLandsOnTarget() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title:"History",width:64,height:64,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for:.seconds(3600)) }
        addTeardownBlock { try? await coordinator.close(initial.version.project,owner:owner) }
        await model.run("layer.new.layer")
        await model.run("select.rect",["x":.number(4),"y":.number(4),"width":.number(16),"height":.number(16)])
        await model.run("edit.fill",["color":.string("#ff0000")])
        await model.run("select.deselect")
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.document?.history.count,5)
        XCTAssertEqual(model.historyRows.last?.state,.current)
        // A pending Move scale and an armed eyedropper.
        model.openTool(.move)
        let target = try XCTUnwrap(model.transformTarget)
        await model.finishMove(target,to:CGRect(x:target.rect.minX,y:target.rect.minY,width:target.rect.width*2,height:target.rect.height*2),angle:0)
        XCTAssertNotNil(model.pending)
        model.sampling = .brush
        let revision = model.snapshot.version.revision
        await model.jumpHistory(to:1)
        XCTAssertNil(model.error)
        XCTAssertNil(model.pending)
        XCTAssertNil(model.sampling)
        XCTAssertEqual(model.snapshot.document?.history.count,2)
        XCTAssertEqual(model.snapshot.document?.historyIndex,1)
        XCTAssertEqual(model.snapshot.document?.redoHistory?.count,3)
        XCTAssertEqual(model.snapshot.version.revision,revision+1,"One revision for the whole jump")
        XCTAssertEqual(model.historyRows.map(\.state),[.past,.current,.redo,.redo,.redo])
        // The current row runs nothing (the engine would still bump the revision).
        await model.jumpHistory(to:1)
        XCTAssertEqual(model.snapshot.version.revision,revision+1)
        // Forward: the redo steps are applied.
        await model.jumpHistory(to:3)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.document?.history.count,4)
        XCTAssertEqual(model.snapshot.document?.redoHistory?.count,1)
        XCTAssertEqual(model.snapshot.version.revision,revision+2)
        // Crop's unapplied frame is dropped too, then the jump runs.
        model.openTool(.crop)
        model.setCropRect(CGRect(x:8,y:8,width:20,height:20))
        XCTAssertTrue(model.cropDirty)
        await model.jumpHistory(to:0)
        XCTAssertFalse(model.cropDirty)
        XCTAssertEqual(model.snapshot.document?.history.count,1)
        XCTAssertEqual(model.snapshot.document?.redoHistory?.count,4)
        XCTAssertTrue(model.snapshot.canRedo);XCTAssertFalse(model.snapshot.canUndo)
    }

    /// A floating piece (an agent batch can end in `select.float`) goes back first, as Undo puts it back: the jump
    /// lands on the row's step, not one shifted by a Move step.
    func testHistoryJumpPutsAFloatingPieceBack() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title:"History float",width:32,height:32,background:"white",owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for:.seconds(3600)) }
        addTeardownBlock { try? await coordinator.close(initial.version.project,owner:owner) }
        await model.run("edit.fill",["color":.string("#ff0000")])
        let filled = model.snapshot.rgba
        await model.run("select.rect",["x":.number(4),"y":.number(4),"width":.number(8),"height":.number(8)])
        await model.run("select.float",["dx":.number(5),"dy":.number(0)])
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.document?.history.count,3)
        let revision = model.snapshot.version.revision
        await model.jumpHistory(to:1)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.document?.history.count,2)
        XCTAssertEqual(model.snapshot.document?.redoHistory,["Rectangular Marquee"])
        XCTAssertEqual(model.snapshot.version.revision,revision+1)
        XCTAssertEqual(model.snapshot.rgba,filled)
    }

    /// An agent's batch (any number of commands) is one History row, labelled as Senko's edit.
    func testSenkoEditsShowAsOneStep() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title:"Senko history",width:32,height:24,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for:.seconds(3600)) }
        addTeardownBlock { try? await coordinator.close(initial.version.project,owner:owner) }
        let before = model.historyRows.count
        let live = model.snapshot
        let agentVersion = try await coordinator.agentVersion(live.version.project)
        let agent = try await coordinator.agentEdit(live.version.project,revision:live.version.revision,
            commands:[.init(id:"image.adjustments.invert"),.init(id:"edit.fill",params:["color":.string("#336699")]),
                      .init(id:"image.adjustments.desaturate")],version:agentVersion)
        model.receive(agent)
        let rows = model.historyRows
        XCTAssertEqual(rows.count,before+1)
        XCTAssertEqual(rows.last?.label,"Senko Edit")
        XCTAssertEqual(rows.last?.title,"Senko edit")
        XCTAssertEqual(rows.last?.senko,true)
        XCTAssertEqual(rows.last?.state,.current)
        XCTAssertFalse(rows.dropLast().contains(where:\.senko))
    }

    /// Scaling a raster layer opens a pending transform (a staged preview, no history) that ✓ commits once and ✕, Undo
    /// or an agent edit cancel.
    func testPendingTransformCommitsOrCancelsOnEveryExit() async throws {
        let (model, coordinator, _, b) = try await twoLayerModel("Pending")
        model.openTool(.move)
        let target = try XCTUnwrap(model.transformTarget)
        let rgba = model.snapshot.rgba, history = model.snapshot.document?.history.count ?? 0, version = model.snapshot.version
        let bigger = CGRect(x:target.rect.minX,y:target.rect.minY,width:target.rect.width*2,height:target.rect.height*2)
        await model.finishMove(target,to:bigger,angle:0)
        XCTAssertNotNil(model.pending)
        XCTAssertEqual(model.snapshot.version,version,"A pending transform is not an edit")
        XCTAssertEqual(model.snapshot.document?.history.count,history)
        // ✕
        model.cancelPending()
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.snapshot.rgba,rgba)
        // ✓: exactly one new step.
        await model.finishMove(target,to:bigger,angle:0)
        await model.commitPending()
        XCTAssertNil(model.error)
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.snapshot.document?.history.count,history+1)
        let scaled = try XCTUnwrap(bounds(model,b))
        // 16 px doubled; bicubic resampling may spread a pixel of edge on each side.
        XCTAssertEqual(scaled[2]-scaled[0],32,accuracy:2.5)
        // Undo cancels the pending transform and adds nothing.
        let next = try XCTUnwrap(model.transformTarget)
        let committed = model.snapshot.document?.history.count
        await model.finishMove(next,to:next.rect.insetBy(dx:4,dy:4),angle:0)
        XCTAssertNotNil(model.pending)
        await model.apply(.undo)
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.snapshot.document?.history.count,committed)
        // Saving (as Done, Share and going to the background do) commits it first.
        let beforeSave = model.snapshot.document?.history.count ?? 0
        await model.finishMove(next,to:next.rect.insetBy(dx:-2,dy:-2),angle:0)
        XCTAssertNotNil(model.pending)
        await model.save()
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.snapshot.document?.history.count,beforeSave+1)
        XCTAssertTrue(model.snapshot.isSaved)
        // An agent edit arriving cancels it too.
        await model.finishMove(next,to:next.rect,angle:15)
        XCTAssertNotNil(model.pending)
        let live = model.snapshot
        let agentVersion = try await coordinator.agentVersion(live.version.project)
        let agent = try await coordinator.agentEdit(live.version.project,revision:live.version.revision,
            commands:[.init(id:"image.adjustments.invert")],version:agentVersion)
        model.receive(agent)
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.snapshot.version,agent.version)
    }

    /// The canvas menu's Arrange and Duplicate run the engine's layer commands on the active layer, one undo step each;
    /// opening the menu commits an open free transform first (a menu item is another edit) and, with Move's
    /// Auto-Select, picks the layer under the press.
    func testArrangeAndDuplicateFromMenuActions() async throws {
        let (model, _, a, b) = try await twoLayerModel("Menu")
        func order() -> [UInt64] { model.snapshot.document?.flattenedLayers.map(\.id).filter { $0 == a || $0 == b } ?? [] }
        let start = order()
        model.openTool(.move)
        await model.prepareMenu(at:CGPoint(x:10,y:10))
        XCTAssertEqual(model.snapshot.document?.activeLayer,a,"A press in Move with Auto-Select picks the layer under it")
        var history = model.snapshot.document?.history.count ?? 0
        XCTAssertTrue(model.menuEnabled(.bringToFront))
        await model.menuAction(.bringToFront)
        XCTAssertNil(model.error)
        XCTAssertEqual(order(),start.reversed(),"A is now above B")
        XCTAssertEqual(model.snapshot.document?.history.count,history+1)
        history += 1
        let count = model.snapshot.document?.flattenedLayers.count ?? 0
        await model.menuAction(.duplicate)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.document?.flattenedLayers.count,count+1)
        XCTAssertEqual(model.snapshot.document?.history.count,history+1)
        XCTAssertFalse(model.menuItems.contains(.editContents),"Edit Contents is for Smart Objects")
        // An open free transform is committed (one step) before the menu lists anything.
        let target = try XCTUnwrap(model.transformTarget)
        await model.finishMove(target,to:target.rect.insetBy(dx:-4,dy:-4),angle:0)
        XCTAssertNotNil(model.pending)
        let beforeMenu = model.snapshot.document?.history.count ?? 0
        await model.prepareMenu(at:nil)
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.snapshot.document?.history.count,beforeMenu+1)
    }

    /// A press inside an open free transform's frame opens the menu without committing it or picking; the transform is
    /// committed only when an item runs (then the item is its own step). A press outside commits it, like a tap.
    func testMenuPressInsidePendingFrameKeepsItUntilAnItemRuns() async throws {
        let (model, _, _, b) = try await twoLayerModel("Menu pending")
        model.openTool(.move)
        let target = try XCTUnwrap(model.transformTarget)
        let bigger = target.rect.insetBy(dx:-4,dy:-4)
        await model.finishMove(target,to:bigger,angle:20)
        XCTAssertNotNil(model.pending)
        let history = model.snapshot.document?.history.count ?? 0, version = model.snapshot.version
        await model.prepareMenu(at:CGPoint(x:bigger.midX,y:bigger.midY))
        XCTAssertNotNil(model.pending,"A press inside the frame keeps the transform open")
        XCTAssertEqual(model.snapshot.version,version)
        XCTAssertEqual(model.snapshot.document?.history.count,history)
        XCTAssertEqual(model.snapshot.document?.activeLayer,b)
        await model.menuAction(.duplicate)
        XCTAssertNil(model.error)
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.snapshot.document?.history.count,history+2,"The transform, then the duplicate")
        // Outside: committed (and Auto-Select picks the layer there).
        let next = try XCTUnwrap(model.transformTarget)
        await model.finishMove(next,to:next.rect.insetBy(dx:-2,dy:-2),angle:0)
        XCTAssertNotNil(model.pending)
        let before = model.snapshot.document?.history.count ?? 0
        await model.prepareMenu(at:CGPoint(x:10,y:10))
        XCTAssertNil(model.pending)
        XCTAssertEqual(model.snapshot.document?.history.count,before+1)
    }

    /// The menu's enabled states are the registry's for the layer it acts on, re-read when it opens (a pick or an
    /// outside edit since the last command): Cut needs pixels (the engine's `has_pixels`), so a text layer has it disabled.
    func testMenuEnabledStatesAreFreshForTheLayerItActsOn() async throws {
        let (model, coordinator, _, b) = try await twoLayerModel("Menu states")
        await model.run("type.create",["text":.string("Hi"),"size":.number(16),"x":.number(4),"y":.number(40)])
        XCTAssertNil(model.error)
        let text = try XCTUnwrap(model.snapshot.document?.activeLayer)
        XCTAssertNotNil(model.snapshot.document?.active?.text)
        await model.run("select.all")
        // Select the pixel layer behind the model's back (as a pick or an agent does): its commands are now stale.
        model.receive(try await coordinator.run(.init(id:"layer.select",params:["layer":.number(Double(b))]),expected:model.snapshot.version))
        await model.prepareMenu(at:nil)
        XCTAssertTrue(model.menuEnabled(.cut),"A pixel layer cuts")
        model.receive(try await coordinator.run(.init(id:"layer.select",params:["layer":.number(Double(text))]),expected:model.snapshot.version))
        await model.prepareMenu(at:nil)
        XCTAssertFalse(model.menuEnabled(.cut),"A text layer has no pixels to cut")
        XCTAssertTrue(model.menuEnabled(.delete))
        // The last layer can't be deleted.
        let single = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let one = try await single.create(title:"One",width:16,height:16,owner:owner)
        let alone = ImagesEditorModel(snapshot:one,owner:owner,coordinator:single)
        addTeardownBlock { try? await single.close(one.version.project,owner:owner) }
        await alone.prepareMenu(at:nil)
        XCTAssertEqual(alone.snapshot.document?.flattenedLayers.count,1)
        XCTAssertFalse(alone.menuEnabled(.delete))
    }

    /// Preview starts on for adjustments and filters up to 12 MP, off for every other command.
    func testPreviewDefaultsOnOnlyForPixelLooks() {
        XCTAssertTrue(ImagesEditorModel.previewsByDefault("image.adjustments.hueSaturation",pixels:1_000_000))
        XCTAssertTrue(ImagesEditorModel.previewsByDefault("filter.blur.gaussianBlur",pixels:12_000_000))
        XCTAssertFalse(ImagesEditorModel.previewsByDefault("filter.blur.gaussianBlur",pixels:12_000_001))
        for id in ["image.imageSize","image.canvasSize","image.rotate","image.trim","layer.duplicate","edit.fill"] {
            XCTAssertFalse(ImagesEditorModel.previewsByDefault(id,pixels:100),id)
        }
    }

    /// A command form's live preview is a staged render: no revision, no history; Apply adds one step and Cancel none.
    func testLivePreviewDoesNotTouchHistoryUntilApply() async throws {
        let (model, _, _, _) = try await twoLayerModel("Preview")
        let version = model.snapshot.version, history = model.snapshot.document?.history.count ?? 0, rgba = model.snapshot.rgba
        func staged() async -> Bool {
            for _ in 0..<100 where model.stagedImage == nil { try? await Task.sleep(for:.milliseconds(50)) }
            return model.stagedImage != nil
        }
        model.previewCommand("image.adjustments.invert",[:])
        let shown = await staged()
        XCTAssertTrue(shown,"The staged preview renders")
        XCTAssertEqual(model.snapshot.version,version)
        XCTAssertEqual(model.snapshot.document?.history.count,history)
        XCTAssertEqual(model.snapshot.rgba,rgba)
        // Cancel: the canvas goes back to the live pixels, nothing recorded.
        model.cancelCommandPreview()
        XCTAssertNil(model.stagedImage)
        XCTAssertEqual(model.snapshot.document?.history.count,history)
        // Apply: one step, and the staged frame gives way to the committed snapshot.
        model.previewCommand("image.adjustments.invert",[:])
        let again = await staged()
        XCTAssertTrue(again)
        await model.run("image.adjustments.invert")
        XCTAssertNil(model.error)
        XCTAssertNil(model.stagedImage)
        XCTAssertEqual(model.snapshot.document?.history.count,history+1)
    }

    /// An off-centre frame straightened 10° stays on the canvas, so the cropped layer has no transparent band; Straighten
    /// fits from the frame the user set (back to 0° gives it back), and moving a frame keeps its size.
    func testCropOffCentreStraightenStaysInsideCanvas() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title:"Crop2",width:400,height:300,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for:.seconds(3600)) }
        addTeardownBlock { try? await coordinator.close(initial.version.project,owner:owner) }
        await model.run("edit.fill",["color":.string("#ff0000")])
        XCTAssertNil(model.error)
        model.openTool(.crop)
        model.setCropRect(CGRect(x:200,y:200,width:200,height:100))
        model.setCropAngle(10)
        let rect = try XCTUnwrap(model.crop?.rect)
        for (sx,sy) in [(-1.0,-1.0),(1,-1),(1,1),(-1,1)] {
            let t = 10 * Double.pi / 180, lx = sx*rect.width/2, ly = sy*rect.height/2
            let x = rect.midX + lx*cos(t) - ly*sin(t), y = rect.midY + lx*sin(t) + ly*cos(t)
            XCTAssertTrue(x >= -0.01 && x <= 400.01 && y >= -0.01 && y <= 300.01,"corner \(x),\(y)")
        }
        // Back to 0° gives the frame back; a move keeps its size.
        model.setCropAngle(0)
        XCTAssertEqual(model.crop?.rect,CGRect(x:200,y:200,width:200,height:100))
        model.setCropRect(CGRect(x:350,y:250,width:200,height:100),slide:true)
        XCTAssertEqual(model.crop?.rect,CGRect(x:200,y:200,width:200,height:100))
        model.setCropAngle(10)
        await model.applyCrop()
        XCTAssertNil(model.error)
        XCTAssertEqual(Double(model.snapshot.width),rect.width,accuracy:1)
        XCTAssertEqual(Double(model.snapshot.height),rect.height,accuracy:1)
        let alpha = stride(from:3,to:model.snapshot.rgba.count,by:4).map { model.snapshot.rgba[$0] }
        XCTAssertFalse(alpha.isEmpty)
        XCTAssertTrue(alpha.allSatisfy { $0 == 255 },"No transparent band after the straightened crop")
    }

    /// Crop: the draft opens at the full canvas; 1:1 on a 400×300 image frames 300×300 and ✓ is one undo step; a 10° straighten
    /// shrinks the frame inside the rotated canvas and is one step too. Undo or leaving the tool drops an unapplied draft.
    func testCropAppliesAspectAndStraighten() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title:"Crop",width:400,height:300,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for:.seconds(3600)) }
        addTeardownBlock { try? await coordinator.close(initial.version.project,owner:owner) }
        model.openTool(.crop)
        XCTAssertEqual(model.crop?.rect,CGRect(x:0,y:0,width:400,height:300))
        XCTAssertFalse(model.cropCanApply,"The full canvas at 0° is nothing to apply")
        model.setCropAspect(1)
        XCTAssertEqual(model.crop?.rect.size,CGSize(width:300,height:300))
        XCTAssertTrue(model.cropCanApply)
        let history = model.snapshot.document?.history.count ?? 0
        await model.applyCrop()
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.width,300);XCTAssertEqual(model.snapshot.height,300)
        XCTAssertEqual(model.snapshot.document?.history.count,history+1)
        XCTAssertEqual(model.crop?.rect,CGRect(x:0,y:0,width:300,height:300),"A fresh draft frames the new canvas")
        // Undo brings the 400×300 canvas back.
        await model.apply(.undo)
        XCTAssertEqual(model.snapshot.width,400)
        // Straighten 10°: the frame shrinks to fit inside the rotated canvas.
        model.openTool(.crop)
        model.setCropAngle(10)
        let draft = try XCTUnwrap(model.crop)
        XCTAssertEqual(draft.angle,10)
        XCTAssertLessThan(draft.rect.width,400);XCTAssertLessThan(draft.rect.height,300)
        let before = model.snapshot.document?.history.count ?? 0
        let produced = try XCTUnwrap(model.cropSize)
        await model.applyCrop()
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.document?.history.count,before+1)
        XCTAssertLessThan(model.snapshot.width*model.snapshot.height,400*300)
        // The rounded frame is kept a pixel inside the turned canvas, so it may shrink a few pixels: the readout says by how much.
        XCTAssertEqual(model.snapshot.width,produced.width);XCTAssertEqual(model.snapshot.height,produced.height)
        XCTAssertLessThanOrEqual(Double(model.snapshot.width),draft.rect.width.rounded()+1)
        // An unapplied draft is dropped by Undo (which then steps back no further) and by leaving the tool.
        model.openTool(.crop);model.setCropAspect(1)
        let steps = model.snapshot.document?.history.count ?? 0
        await model.apply(.undo)
        XCTAssertEqual(model.snapshot.document?.history.count,steps)
        XCTAssertFalse(model.cropCanApply)
        model.setCropAspect(1)
        model.openTool(.paint)
        XCTAssertNil(model.crop)
        XCTAssertEqual(model.snapshot.document?.history.count,steps)
    }

    /// Off-centre frames straightened and applied keep every rotated corner a pixel inside the canvas after rounding: the
    /// cropped image has no transparent band (Android twin: offCentreStraightenedCropHasNoTransparentBand). The size readout
    /// is the size ✓ produces.
    func testStraightenedCropFramesNeverLeaveATransparentEdge() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title:"Band",width:400,height:300,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for:.seconds(3600)) }
        addTeardownBlock { try? await coordinator.close(initial.version.project,owner:owner) }
        await model.run("select.all")
        await model.run("edit.fill",["color":.string("#3366cc")])
        await model.run("select.deselect")
        XCTAssertNil(model.error)
        let cases: [(CGRect, Double)] = [(CGRect(x:230,y:150,width:170,height:150),15), (CGRect(x:0,y:0,width:171,height:131),-21.7),
                                         (CGRect(x:120,y:100,width:201,height:99),7.3), (CGRect(x:0,y:0,width:400,height:300),44)]
        for (rect, angle) in cases {
            model.openTool(nil);model.openTool(.crop)
            model.setCropRect(rect);model.setCropAngle(angle)
            XCTAssertTrue(model.cropCanApply,"angle \(angle)")
            let size = try XCTUnwrap(model.cropSize)
            await model.applyCrop()
            XCTAssertNil(model.error)
            XCTAssertEqual(model.snapshot.width,size.width,"angle \(angle): the readout is the produced size")
            XCTAssertEqual(model.snapshot.height,size.height,"angle \(angle)")
            let alpha = stride(from:3,to:model.snapshot.rgba.count,by:4).map { model.snapshot.rgba[$0] }
            XCTAssertFalse(alpha.isEmpty)
            XCTAssertEqual(alpha.filter { $0 != 255 }.count,0,"angle \(angle): \(model.snapshot.width)x\(model.snapshot.height) has non-opaque pixels")
            await model.apply(.undo)
            XCTAssertEqual(model.snapshot.width,400)
        }
        // Pure: every rounded straightened frame keeps its rotated corners inside by the margin.
        for angle in [-45.0,-33.3,-0.1,3.7,22.5,45] {
            for rect in [CGRect(x:0,y:0,width:400,height:300),CGRect(x:250,y:180,width:160,height:140),CGRect(x:120.2,y:80.7,width:99.9,height:99.9)] {
                let frame = ImagesEditorModel.cropFrame(.init(rect:rect,aspect:nil,angle:angle),canvas:CGSize(width:400,height:300))
                let t = angle * .pi / 180, w = Double(frame.width), h = Double(frame.height)
                let cx = Double(frame.x)+w/2, cy = Double(frame.y)+h/2
                for (sx,sy) in [(-1.0,-1.0),(1,-1),(1,1),(-1,1)] {
                    let x = cx + sx*w/2*cos(t) - sy*h/2*sin(t), y = cy + sx*w/2*sin(t) + sy*h/2*cos(t)
                    XCTAssertTrue(x >= 1-1e-6 && x <= 399+1e-6 && y >= 1-1e-6 && y <= 299+1e-6,"angle \(angle) rect \(rect) corner \(x),\(y)")
                }
            }
        }
    }

    /// A pinch that starts on the crop frame: the first finger drags it, the second cancels the drag, and the frame (with the
    /// base Straighten fits from) goes back to what it was. A drag that ends because the image changed restores nothing.
    func testCancelledCropDragRestoresTheFrameButAStaleOneDoesNot() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title:"Cancel",width:400,height:300,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for:.seconds(3600)) }
        addTeardownBlock { try? await coordinator.close(initial.version.project,owner:owner) }
        model.openTool(.crop)
        model.setCropAspect(key:"4x3");model.setCropRect(CGRect(x:40,y:30,width:200,height:150));model.setCropAngle(10)
        let began = try XCTUnwrap(model.crop), base = model.cropBase, version = model.snapshot.version
        model.setCropRect(began.rect.offsetBy(dx:30,dy:20),slide:true)
        XCTAssertNotEqual(model.crop,began)
        model.restoreCrop(began,base:base,version:version)
        XCTAssertEqual(model.crop,began)
        XCTAssertEqual(model.cropBase,base)
        // Stale: the image changed under the drag (a new revision reset the frame); nothing is put back.
        model.setCropRect(began.rect.offsetBy(dx:30,dy:20),slide:true)
        await model.run("image.adjustments.invert")
        XCTAssertNil(model.error)
        let now = model.crop
        model.restoreCrop(began,base:base,version:version)
        XCTAssertEqual(model.crop,now)
    }

    /// Position & size was filled from an open transform's box; if that transform was committed (or dropped) before Apply,
    /// applying the fields would turn the pixels again: refused as stale, nothing recorded. Opened on the image as it is,
    /// Apply moves the box exactly, as one step (Android twin: positionApplyIsRefusedAfterThePendingTransformChanged).
    func testPositionApplyIsRefusedAfterThePendingTransformChanged() async throws {
        let (model, _, _, _) = try await twoLayerModel("Position")
        model.openTool(.move)
        let target = try XCTUnwrap(model.transformTarget)
        await model.finishMove(target,to:target.rect,angle:15)
        let open = try XCTUnwrap(model.pending)
        let opened = model.snapshot.version
        await model.commitPending()
        XCTAssertNil(model.error)
        let steps = model.snapshot.document?.history.count ?? 0, version = model.snapshot.version
        await model.applyPosition(open.rect,angle:open.angle,target:target,opened:opened,pendingOpen:true)
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.snapshot.document?.history.count,steps)
        XCTAssertEqual(model.snapshot.version,version)
        model.error = nil
        // The transform still open but the sheet opened without one: also stale.
        let now = try XCTUnwrap(model.transformTarget)
        await model.finishMove(now,to:now.rect.insetBy(dx:-4,dy:-4),angle:0)
        XCTAssertNotNil(model.pending)
        await model.applyPosition(now.rect,angle:0,target:now,opened:model.snapshot.version,pendingOpen:false)
        XCTAssertNotNil(model.error)
        XCTAssertNotNil(model.pending)
        model.error = nil
        model.cancelPending()
        let fresh = try XCTUnwrap(model.transformTarget)
        await model.applyPosition(fresh.rect.offsetBy(dx:3,dy:0),angle:0,target:fresh,opened:model.snapshot.version,pendingOpen:false)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.document?.history.count,steps+1)
    }

    /// Move → Text with a transform open: the commit lands after Text opened, and Text records that revision (it isn't stale).
    func testOpeningTextWhileATransformCommitsKeepsTextCurrent() async throws {
        let (model, _, _, _) = try await twoLayerModel("Move text")
        model.openTool(.move)
        let target = try XCTUnwrap(model.transformTarget)
        await model.finishMove(target,to:target.rect.insetBy(dx:-4,dy:-4),angle:0)
        XCTAssertNotNil(model.pending)
        let history = model.snapshot.document?.history.count ?? 0
        model.openTool(.text)
        for _ in 0..<200 where model.pending != nil || model.busy || model.toolVersion != model.snapshot.version {
            try await Task.sleep(for:.milliseconds(25))
        }
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.document?.history.count,history+1,"The transform committed")
        XCTAssertEqual(model.toolVersion,model.snapshot.version,"Text is not stale")
        XCTAssertEqual(model.selectedTool,.text)
    }

    func testCurveGraphMatchesPinnedPhotoCraftSplineValues() {
        // Golden samples obtained from the pinned core's curve_lut, including
        // sorted inputs and an overshooting curve clipped at both ends.
        let indices = [0,256,512,1024,1536,2048,2560,3072,3584,4095]
        let cases: [([[Double]],[Float])] = [
            ([[0,0],[127.5,196],[255,255]],[0,0.11263269,0.22369024,0.43477935,0.62066615,0.7687496,0.8706411,0.93475384,0.9736889,1]),
            ([[255,0],[64,250],[0,255],[160,0]],[1,1,1,0.981722,0.69950396,0.31999546,0.0041949637,0,0,0])
        ]
        for (points,expected) in cases {
            let actual = ImagesCurveGraph.lut(points)
            for (index,value) in zip(indices,expected) { XCTAssertEqual(actual[index],value,accuracy:0.000001) }
        }
    }

    func testMaskViewThumbnailAndSmartContentsReturnUseContainingProject() async throws {
        let store = try temporaryStore(), coordinator = ImagesCoordinator(store:store), owner = UUID()
        var current = try await coordinator.importPNG(fixturePNG,title:"Mask",owner:owner)
        let original = current.rgba
        current = try await coordinator.run(.init(id:"layer.layerMask.revealAll"),expected:current.version)
        current = try await coordinator.run(.init(id:"view.layerMask",params:["mode":.string("gray")]),expected:current.version)
        XCTAssertEqual(current.rgba,Data(repeating:255,count:8))
        _ = try await coordinator.save(expected:current.version)
        let record = try store.load(current.version.project)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(record.thumbnail as CFData,nil))
        let thumbnail = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source,0,nil))
        XCTAssertEqual(thumbnail.width,2); XCTAssertEqual(thumbnail.height,1)
        // A white mask canvas must never replace the colored library thumbnail.
        let pixels = try XCTUnwrap(thumbnail.dataProvider?.data) as Data
        XCTAssertNotEqual(pixels,Data(repeating:255,count:pixels.count))
        current = try await coordinator.run(.init(id:"view.layerMask",params:["mode":.string("off")]),expected:current.version)
        XCTAssertEqual(current.rgba,original)
        current = try await coordinator.run(.init(id:"layer.smartObjects.convertToSmartObject"),expected:current.version)
        current = try await coordinator.run(.init(id:"layer.smartObjects.editContents"),expected:current.version)
        XCTAssertNotNil(current.document?.contentsParent)
        current = try await coordinator.apply(.invert,expected:current.version)
        let contents = current.rgba
        current = try await coordinator.run(.init(id:"senko.closeContents"),expected:current.version)
        XCTAssertNil(current.document?.contentsParent)
        XCTAssertEqual(current.rgba,contents)
        current = try await coordinator.apply(.undo,expected:current.version)
        XCTAssertEqual(current.rgba,original)
        try await coordinator.close(current.version.project,owner:owner)
    }

    /// Every command the Adjust and Effects panels can list has a curated title, and every curated
    /// parameter is one the engine's signature really has (src/shared/images/ui/command-labels.json).
    func testCuratedLabelsCoverAdjustAndEffectsCommands() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let first = try await coordinator.importPNG(fixturePNG,title:"Labels",owner:owner)
        let registered = try await coordinator.commands(first.version.project)
            .filter { $0.id.hasPrefix("image.adjustments.") || $0.id.hasPrefix("filter.") }
        let json = try SlidesSharedCases.json("shared/images/ui/command-labels.json")["commands"]
        var missing: [String] = [], unknown: [String] = [], outside: [String] = []
        for command in registered {
            guard case .object(let entries) = json, let entry = entries[command.id] else { missing.append(command.id); continue }
            XCTAssertFalse(entry["title"].text.isEmpty, command.id)
            let names = Set(ImagesParameter.fields(command.params).map(\.id))
            guard case .object(let params) = entry["params"] else { continue }
            for name in params.keys where !names.contains(name) { unknown.append("\(command.id).\(name)") }
            // A curated slider range never reaches outside what the engine accepts.
            for field in ImagesParameter.fields(command.params) {
                guard case .object = params[field.id] ?? .null, let spec = params[field.id], spec["min"] != .null,
                      let match = field.descriptor.range(of: #"^-?\d+(\.\d+)?\.\.-?\d+(\.\d+)?"#, options: .regularExpression)
                else { continue }
                let bounds = field.descriptor[match].components(separatedBy: "..").compactMap(Double.init)
                if bounds.count == 2, spec["min"].number < bounds[0] || spec["max"].number > bounds[1] { outside.append("\(command.id).\(field.id)") }
            }
        }
        XCTAssertEqual(missing, [], "Commands with no entry in command-labels.json")
        XCTAssertEqual(unknown, [], "Curated parameters the engine does not declare")
        XCTAssertEqual(outside, [], "Curated slider ranges wider than the engine's")
        XCTAssertGreaterThan(registered.count, 100)
        try await coordinator.close(first.version.project,owner:owner)
    }

    /// More › search and Adjust list the same registry rows and open the same form: every `image.adjustments.*`
    /// hit is curated (sliders); only the uncurated commands a search also finds (Layer › New Adjustment Layer)
    /// keep generated fields.
    func testSearchHitsForAdjustmentsOpenCuratedFormsAndOnlyAdjustmentLayersStayGenerated() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let first = try await coordinator.importPNG(fixturePNG,title:"Search",owner:owner)
        let commands = try await coordinator.commands(first.version.project).filter(\.listable)
        let labels = ImagesCommandLabels.shared
        for query in ["brightness", "hue"] {
            let hits = commands.filter { labels.matches($0, query: query, localize: { $0 }) }
            let adjustments = hits.filter { $0.id.hasPrefix("image.adjustments.") }
            let generated = hits.filter { !labels.isCurated($0.id) }.map(\.id)
            print("C3 search \(query): curated \(hits.filter { labels.isCurated($0.id) }.map(\.id)) generated \(generated)")
            XCTAssertFalse(adjustments.isEmpty, query)
            for hit in adjustments {
                XCTAssertTrue(labels.isCurated(hit.id), hit.id)
                let controls = ImagesParameter.fields(hit.params).map { ImagesParameter.control(for: $0, command: hit.id) }
                XCTAssertTrue(controls.contains { if case .slider = $0 { true } else { false } }, "\(hit.id) has no slider")
            }
            XCTAssertTrue(generated.allSatisfy { !$0.hasPrefix("image.adjustments.") }, "\(generated)")
        }
        try await coordinator.close(first.version.project,owner:owner)
    }

    /// A finished edit saves itself after the autosave delay; a second edit restarts the countdown, and the
    /// header settles on "Saved". The clock is manual, so nothing sleeps.
    func testFinishedEditAutosavesAndANewEditRestartsTheCountdown() async throws {
        actor ManualClock {
            private var waiters: [CheckedContinuation<Void, Never>] = []
            private(set) var requests = 0
            func sleep() async { requests += 1; await withCheckedContinuation { waiters.append($0) } }
            func fire() { let parked = waiters; waiters = []; parked.forEach { $0.resume() } }
            var pending: Int { waiters.count }
        }
        let clock = ManualClock()
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title:"Autosave",width:16,height:12,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.autosaveSleep = { _ in await clock.sleep() }
        func until(_ condition: () async -> Bool) async {
            for _ in 0..<500 { if await condition() { return }; try? await Task.sleep(for: .milliseconds(10)) }
        }
        await model.apply(.invert)
        XCTAssertNil(model.error)
        XCTAssertFalse(model.snapshot.isSaved)
        await until { await clock.pending == 1 }
        // A second edit before the countdown ends restarts it: the first wait is cancelled.
        await model.apply(.invert)
        await until { await clock.pending == 2 }
        let requested = await clock.requests
        XCTAssertEqual(requested, 2)
        XCTAssertFalse(model.snapshot.isSaved)
        await clock.fire()
        await until { await MainActor.run { model.snapshot.isSaved } }
        XCTAssertTrue(model.snapshot.isSaved)
        XCTAssertEqual(ImagesChrome.saveStateText(busy: model.busy, saved: model.snapshot.isSaved, failed: model.saveFailed), "Saved")
        // The save itself does not start another countdown.
        try? await Task.sleep(for: .milliseconds(100))
        let pendingAfter = await clock.pending
        XCTAssertEqual(pendingAfter, 0)
        try await coordinator.close(initial.version.project,owner:owner)
    }

    /// An autosave never starts during a canvas gesture (its busy period would cancel the stroke): the gesture
    /// holds the countdown, and its end starts a fresh one.
    func testAutosaveWaitsForAnActiveCanvasGesture() async throws {
        actor ManualClock {
            private var waiters: [CheckedContinuation<Void, Never>] = []
            private(set) var requests = 0
            func sleep() async { requests += 1; await withCheckedContinuation { waiters.append($0) } }
            func fire() { let parked = waiters; waiters = []; parked.forEach { $0.resume() } }
            var pending: Int { waiters.count }
        }
        let clock = ManualClock()
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title:"Gesture",width:16,height:12,owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        model.autosaveSleep = { _ in await clock.sleep() }
        func until(_ condition: () async -> Bool) async {
            for _ in 0..<500 { if await condition() { return }; try? await Task.sleep(for: .milliseconds(10)) }
        }
        await model.apply(.invert)
        await until { await clock.pending == 1 }
        // The person starts drawing; the countdown then elapses while the finger is down.
        model.gestureBegan()
        XCTAssertTrue(model.gestureActive)
        await clock.fire()
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(model.busy, "An autosave began during the gesture")
        XCTAssertFalse(model.snapshot.isSaved, "An autosave ran during the gesture")
        let duringGesture = await clock.requests
        XCTAssertEqual(duringGesture, 1, "No new countdown while the gesture is active")
        // The gesture ends: a new countdown starts, and when it elapses the image saves.
        model.gestureEnded()
        XCTAssertFalse(model.gestureActive)
        await until { await clock.pending == 1 }
        let afterGesture = await clock.requests
        XCTAssertEqual(afterGesture, 2)
        XCTAssertFalse(model.snapshot.isSaved)
        await clock.fire()
        await until { model.snapshot.isSaved }
        XCTAssertTrue(model.snapshot.isSaved)
        try await coordinator.close(initial.version.project,owner:owner)
    }

    func testStructuredAdjustmentParametersReachNativeEngineAndUndo() async throws {
        let fields = ImagesParameter.fields(#"{"points":json,"red":json,"gamma":number,"legacy":bool,"offset":[x,y]}"#)
        let params = try ImagesParameter.parameters(fields:fields,values:["points":"[[0,255],[255,0]]", "red":"[[0,0],[255,255]]"])
        guard case .array(let rows) = params["points"], rows.count == 2 else { return XCTFail("Curve points were not a nested array") }
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let first = try await coordinator.importPNG(fixturePNG,title:"Curves",owner:owner)
        let changed = try await coordinator.run(.init(id:"image.adjustments.curves",params:params),expected:first.version)
        XCTAssertNotEqual(changed.rgba,first.rgba)
        let undone = try await coordinator.apply(.undo,expected:changed.version)
        XCTAssertEqual(undone.rgba,first.rgba)
        let vector = try ImagesParameter.parameters(fields:fields,values:["offset":"1, 2"])
        guard case .array(let pair) = vector["offset"] else { return XCTFail("Vector became text") }
        XCTAssertEqual(pair.count,2)
        for values in [["points":"[[0,1]"],["gamma":"NaN"],["legacy":"yes"],["offset":"1,,2"]] {
            XCTAssertThrowsError(try ImagesParameter.parameters(fields:fields,values:values))
        }
        try await coordinator.close(first.version.project,owner:owner)
    }

    func testAgentSmartContentsPersistAsOneUndoWithoutReplacingUserCanvas() async throws {
        let coordinator = ImagesCoordinator(store:try temporaryStore()), owner = UUID()
        let first = try await coordinator.importPNG(fixturePNG,title:"Smart",owner:owner)
        let version = try await coordinator.agentVersion(first.version.project)
        let edited = try await coordinator.agentEdit(first.version.project,revision:first.version.revision,
            commands:[.init(id:"layer.smartObjects.convertToSmartObject"),
                      .init(id:"layer.smartObjects.editContents"),
                      .init(id:"image.adjustments.invert")],version:version)
        XCTAssertEqual(edited.version.session,first.version.session)
        XCTAssertEqual(edited.title,first.title)
        XCTAssertTrue(edited.isSaved)
        XCTAssertTrue(edited.document?.flattenedLayers.contains { $0.kind == "Smart Object" } == true)
        XCTAssertNotEqual(edited.rgba,first.rgba)
        let undone = try await coordinator.apply(.undo,expected:edited.version)
        XCTAssertEqual(undone.rgba,first.rgba)
        XCTAssertFalse(undone.document?.flattenedLayers.contains { $0.kind == "Smart Object" } == true)
        try await coordinator.close(first.version.project,owner:owner)
        let reopened = try await coordinator.open(first.version.project,owner:owner)
        XCTAssertEqual(reopened.rgba,first.rgba)
        try await coordinator.close(first.version.project,owner:owner)
    }

    func testDeniedAgentWritesStopAtThePermissionGateBeforePathParsing() async {
        let key = "offloadPermission.senko-images"
        let original = UserDefaults.standard.object(forKey:key)
        defer {
            if let original { UserDefaults.standard.set(original,forKey:key) }
            else { UserDefaults.standard.removeObject(forKey:key) }
        }
        OffloadPermissionManager.shared.setPermissionLevel(.notAllowed,for:"senko-images")
        for action in ["create","import","edit","place","export"] {
            let result = await Task.detached {
                let output = ImagesOffloadBridge.run(args:[action,"--file","/outside/missing.png"],fsContext:0)
                let envelope = output["json"] as? NSDictionary
                let error = envelope?["error"] as? NSDictionary
                return (output["exit"] as? Int,error?["code"] as? String)
            }.value
            XCTAssertEqual(result.0,4,action)
            XCTAssertEqual(result.1,"authorization_denied",action)
        }
    }

    func testClosedLayerTargetingAndReadonlyContentsUseTheAgentVersion() async throws {
        let store = try temporaryStore(),coordinator = ImagesCoordinator(store:store),owner = UUID()
        let first = try await coordinator.importPNG(fixturePNG,title:"Contents",owner:owner)
        try await coordinator.close(first.version.project,owner:owner)
        let inspected = try JSONDecoder().decode(ImagesDocument.self,from:await coordinator.inspectJSON(first.version.project))
        let layer = try XCTUnwrap(inspected.activeLayer)
        let version = try await coordinator.agentVersion(first.version.project)
        _ = try await coordinator.agentEdit(first.version.project,revision:1,commands:[
            .init(id:"layer.setProps",params:["layer":.number(Double(layer)),"name":.string("Targeted")]),
            .init(id:"layer.smartObjects.convertToSmartObject")
        ],version:version)
        let saved = try store.load(first.version.project).native
        let contents = try await coordinator.inspectJSON(first.version.project,contents:[[0]])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with:contents) as? [String:Any])
        XCTAssertEqual(json["readOnlyContentsInspection"] as? Bool,true)
        let freshVersion = try await coordinator.agentVersion(first.version.project)
        XCTAssertEqual(json["version"] as? String,freshVersion)
        XCTAssertEqual(try store.load(first.version.project).native,saved)
        let opened = try await coordinator.open(first.version.project,owner:owner)
        let liveVersion = try await coordinator.agentVersion(first.version.project)
        _ = try await coordinator.inspectJSON(first.version.project,contents:[[0]])
        let unchanged = try await coordinator.current(first.version.project)
        XCTAssertEqual(unchanged.version,opened.version)
        XCTAssertEqual(unchanged.rgba,opened.rgba)
        let edited = try await coordinator.agentEdit(first.version.project,revision:opened.version.revision,commands:[
            .init(id:"layer.smartObjects.editContents",params:["layerPath":.array([.number(0)])]),
            .init(id:"image.adjustments.invert",params:["layerPath":.array([.number(0)])])
        ],version:liveVersion)
        XCTAssertNotEqual(edited.rgba,opened.rgba)
        let undone = try await coordinator.apply(.undo,expected:edited.version)
        XCTAssertEqual(undone.rgba,opened.rgba)
        try await coordinator.close(first.version.project,owner:owner)
    }

    func testManualSettingsDraftCannotOverwriteALaterAgentEdit() async throws {
        let store = try temporaryStore(),coordinator = ImagesCoordinator(store:store),owner = UUID()
        let initial = try await coordinator.importPNG(fixturePNG,title:"Draft",owner:owner)
        let model = ImagesEditorModel(snapshot:initial,owner:owner,coordinator:coordinator)
        let version = try await coordinator.agentVersion(initial.version.project)
        let agent = try await coordinator.agentEdit(initial.version.project,revision:initial.version.revision,
            commands:[.init(id:"image.adjustments.invert")],version:version)
        model.receive(agent)
        let disk = try store.load(initial.version.project).native
        await model.run("image.adjustments.invert",expected:initial.version)
        await model.stroke([CGPoint(x:0,y:0),CGPoint(x:1,y:0)],expected:initial.version)
        await model.select(from:.zero,to:CGPoint(x:1,y:1),expected:initial.version)
        XCTAssertEqual(model.snapshot.version,agent.version)
        XCTAssertEqual(model.snapshot.rgba,agent.rgba)
        XCTAssertEqual(try store.load(initial.version.project).native,disk)
        XCTAssertNotNil(model.error)
        await model.run("image.adjustments.invert",expected:agent.version)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.rgba,initial.rgba)
        try await coordinator.close(initial.version.project,owner:owner)
    }

    func testAddedImageSharesLiveSessionAndPersistsWithUndo() async throws {
        let store = try temporaryStore(), coordinator = ImagesCoordinator(store:try temporaryStore())
        // Use a separate source directory to verify the original file stays unchanged.
        let source = store.root.appendingPathComponent("Photo.png")
        try fixturePNG.write(to:source)
        let owner = UUID()
        let initial = try await coordinator.create(title:"Collage", width:32, height:24, owner:owner)
        let added = try await coordinator.placeImage(from:source, expected:initial.version)
        XCTAssertEqual(added.document?.flattenedLayers.count, 2)
        XCTAssertTrue(added.document?.flattenedLayers.contains { $0.kind == "Smart Object" } == true)
        XCTAssertFalse(added.isSaved)
        XCTAssertEqual(try Data(contentsOf:source), fixturePNG)
        let undone = try await coordinator.apply(.undo, expected:added.version)
        XCTAssertEqual(undone.rgba, initial.rgba)
        XCTAssertEqual(undone.document?.flattenedLayers.count, 1)
        let redone = try await coordinator.apply(.redo, expected:undone.version)
        XCTAssertEqual(redone.rgba, added.rgba)
        try await coordinator.close(initial.version.project, owner:owner)
        let reopened = try await coordinator.open(initial.version.project, owner:owner)
        XCTAssertEqual(reopened.rgba, added.rgba)
        XCTAssertEqual(reopened.document?.flattenedLayers.count, 2)
        try await coordinator.close(initial.version.project, owner:owner)
    }

    func testAtomicFailurePreservesEntirePriorEnvelope() throws {
        var store = try temporaryStore()
        var item = record(store)
        try store.write(item)
        let before = try Data(contentsOf: file(store, item.id))
        item.title = "Changed"
        item.native = Data([4, 5, 6])
        store.fault = .beforeReplace
        XCTAssertThrowsError(try store.write(item))
        XCTAssertEqual(try Data(contentsOf: file(store, item.id)), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.root.path).count, 2)
    }

    func testNamesAreMetadataAndCollisionsNeverOverwrite() throws {
        let store = try temporaryStore()
        let first = record(store), second = record(store)
        try store.write(first); try store.write(second)
        XCTAssertEqual(try store.list().projects.count, 2)
        var changed = first
        changed.title = "../../outside.png"
        try store.write(changed)
        XCTAssertEqual(try store.load(first.id).title, "../../outside.png")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: store.root.path)),
                       Set([first.id.rawValue.uuidString + ".pcraft", second.id.rawValue.uuidString + ".pcraft", "." + first.id.rawValue.uuidString + ".images", "." + second.id.rawValue.uuidString + ".images"]))
        XCTAssertThrowsError(try ImagesStore.title(" \n "))
    }

    func testCorruptionIsReportedAndPreserved() throws {
        let store = try temporaryStore(), id = ImagesProjectID()
        let corrupt = Data("not a project".utf8)
        try corrupt.write(to: file(store, id))
        XCTAssertThrowsError(try store.load(id))
        XCTAssertEqual(try store.list().unreadableCount, 1)
        XCTAssertEqual(try Data(contentsOf: file(store, id)), corrupt)
    }

    func testSymlinksRejectedForFilesRootAndEveryParent() throws {
        let store = try temporaryStore(), outside = try temporaryStore()
        let item = record(store)
        try outside.write(item)
        try FileManager.default.createSymbolicLink(at: file(store, item.id), withDestinationURL: file(outside, item.id))
        XCTAssertThrowsError(try store.load(item.id))
        XCTAssertThrowsError(try store.write(item))
        XCTAssertThrowsError(try store.delete(item.id))
        let link = store.root.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside.root)
        XCTAssertThrowsError(try ImagesStore(root: link).list())
        XCTAssertThrowsError(try ImagesStore(root: link.appendingPathComponent("child")).list())
        XCTAssertThrowsError(try ImagesStore.readSource(file(store, item.id)))
        XCTAssertEqual(try outside.load(item.id).native, item.native)
    }

    func testTraversalAndHardLinksRejected() throws {
        let store = try temporaryStore()
        let traversal = URL(string: store.root.absoluteString + "/../escape")!
        XCTAssertThrowsError(try ImagesStore(root: traversal).list())
        let item = record(store)
        try store.write(item)
        try FileManager.default.linkItem(at: file(store, item.id), to: store.root.appendingPathComponent("hardlink"))
        XCTAssertThrowsError(try store.load(item.id))
        XCTAssertThrowsError(try store.write(item))
    }

    func testRealEnginePixelsUndoRedoSaveDestroyAndReopen() async throws {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let first = try await coordinator.importPNG(fixturePNG, title: "Pixels", owner: owner)
        XCTAssertEqual(first.rgba, Data([255, 0, 0, 255, 0, 255, 0, 128]))
        let flipped = try await coordinator.apply(.flipHorizontal, expected: first.version)
        XCTAssertEqual(flipped.rgba, Data([0, 255, 0, 128, 255, 0, 0, 255]))
        let undone = try await coordinator.apply(.undo, expected: flipped.version)
        XCTAssertEqual(undone.rgba, first.rgba)
        let redone = try await coordinator.apply(.redo, expected: undone.version)
        XCTAssertEqual(redone.rgba, flipped.rgba)
        let inverted = try await coordinator.apply(.invert, expected: redone.version)
        XCTAssertEqual(inverted.rgba, Data([255, 0, 255, 128, 0, 255, 255, 255]))
        let rotated = try await coordinator.apply(.rotate(90), expected: inverted.version)
        XCTAssertEqual(rotated.width, 1); XCTAssertEqual(rotated.height, 2)
        let sized = try await coordinator.apply(.resize(2, 4), expected: rotated.version)
        let receipt = try await coordinator.save(expected: sized.version)
        XCTAssertTrue(receipt.matches(sized.version))
        let png = try await coordinator.exportPNG(first.version.project)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 2); XCTAssertEqual(image.height, 4)
        // Independently decode/export pixels into a specified RGBA format rather
        // than trusting the native preview or ImageIO's original byte layout.
        var decoded = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try decoded.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: image.width, height: image.height,
                                                  bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height)))
        }
        let pixels = stride(from: 0, to: decoded.count, by: 4).map { Array(decoded[$0..<($0 + 4)]) }
        XCTAssertEqual(pixels.filter { $0 == [128, 0, 128, 128] }.count, 4)
        XCTAssertEqual(pixels.filter { $0 == [0, 255, 255, 255] }.count, 4)
        try await coordinator.close(first.version.project, owner: owner)
        let reopened = try await coordinator.open(first.version.project, owner: owner)
        XCTAssertNotEqual(reopened.version.session, first.version.session)
        XCTAssertEqual(reopened.version.revision, 1)
        XCTAssertEqual(reopened.rgba, sized.rgba)
        XCTAssertFalse(reopened.canUndo)
        let editedAgain = try await coordinator.apply(.flipVertical, expected: reopened.version)
        XCTAssertNotEqual(editedAgain.rgba, reopened.rgba)
        try await coordinator.close(first.version.project, owner: owner)
    }

    func testAllRotationsAndFlipsUseNativePixels() async throws {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        var value = try await coordinator.importPNG(fixturePNG, title: "Turns", owner: owner)
        let original = value.rgba
        value = try await coordinator.apply(.rotate(180), expected: value.version)
        XCTAssertEqual(value.rgba, Data([0, 255, 0, 128, 255, 0, 0, 255]))
        value = try await coordinator.apply(.rotate(270), expected: value.version)
        XCTAssertEqual(value.width, 1); XCTAssertEqual(value.height, 2)
        value = try await coordinator.apply(.rotate(270), expected: value.version)
        XCTAssertEqual(value.rgba, original)
        try await coordinator.close(value.version.project, owner: owner)
    }

    func testStaleRevisionSessionAndDelayedReceiptCannotSaveLaterEdits() async throws {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let first = try await coordinator.importPNG(fixturePNG, title: "Receipts", owner: owner)
        let saved = try await coordinator.save(expected: first.version)
        let later = try await coordinator.apply(.invert, expected: first.version)
        XCTAssertFalse(saved.matches(later.version))
        XCTAssertFalse(later.isSaved)
        do { _ = try await coordinator.apply(.invert, expected: first.version); XCTFail("Accepted stale revision") } catch {}
        do { _ = try await coordinator.save(expected: first.version); XCTFail("Saved stale revision") } catch {}
        let model = ImagesEditorModel(snapshot: later, owner: owner, coordinator: coordinator)
        model.receive(first) // A delayed pre-edit save update cannot overwrite current pixels/state.
        XCTAssertEqual(model.snapshot.version, later.version)
        XCTAssertFalse(model.snapshot.isSaved)
        try await coordinator.close(first.version.project, owner: owner)
        let reopened = try await coordinator.open(first.version.project, owner: owner)
        XCTAssertFalse(saved.matches(reopened.version))
        do { _ = try await coordinator.apply(.invert, expected: first.version); XCTFail("Accepted old session") } catch {}
        try await coordinator.close(first.version.project, owner: owner)
    }

    func testSourceUnchangedAndTwoOwnersShareSessionUntilLastClose() async throws {
        let store = try temporaryStore(), source = store.root.appendingPathComponent("source.png")
        try fixturePNG.write(to: source)
        let coordinator = ImagesCoordinator(store: store), firstOwner = UUID(), secondOwner = UUID()
        let first = try await coordinator.importPNG(from: source, owner: firstOwner)
        let second = try await coordinator.open(first.version.project, owner: secondOwner)
        XCTAssertEqual(first.version, second.version)
        let edited = try await coordinator.apply(.invert, expected: second.version)
        try await coordinator.close(first.version.project, owner: firstOwner)
        let remaining = try await coordinator.current(first.version.project)
        XCTAssertEqual(remaining.version, edited.version)
        XCTAssertTrue(remaining.canUndo)
        let model = ImagesEditorModel(snapshot: remaining, owner: secondOwner, coordinator: coordinator)
        model.selectedTool = .image; model.anchorX = "17"; model.zoom = 3; model.pan = CGSize(width: 24, height: 16)
        model.receive(remaining) // Rotation/sheet reconstruction keeps the same model.
        XCTAssertEqual(model.anchorX, "17"); XCTAssertEqual(model.zoom, 3)
        XCTAssertEqual(try Data(contentsOf: source), fixturePNG)
        try await coordinator.close(first.version.project, owner: secondOwner)
        try await coordinator.delete(first.version.project)
        XCTAssertEqual(try Data(contentsOf: source), fixturePNG)
    }

    func testSaveFailureKeepsDirtySessionAndPriorBytesForRetry() async throws {
        let store = try temporaryStore(), owner = UUID(), coordinator = ImagesCoordinator(store: store)
        let initial = try await coordinator.importPNG(fixturePNG, title: "Retry", owner: owner)
        let edited = try await coordinator.apply(.invert, expected: initial.version)
        let destination = file(store, initial.version.project), backup = store.root.appendingPathComponent("backup")
        try FileManager.default.moveItem(at: destination, to: backup)
        try FileManager.default.createSymbolicLink(at: destination, withDestinationURL: backup)
        let oldBytes = try Data(contentsOf: backup)
        do { _ = try await coordinator.save(expected: edited.version); XCTFail("Followed symlink") } catch {}
        let afterFailure = try await coordinator.current(initial.version.project)
        XCTAssertFalse(afterFailure.isSaved)
        XCTAssertEqual(afterFailure.rgba, edited.rgba)
        XCTAssertEqual(try Data(contentsOf: backup), oldBytes)
        try FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: backup, to: destination)
        let receipt = try await coordinator.save(expected: edited.version)
        XCTAssertTrue(receipt.matches(edited.version))
        try await coordinator.close(initial.version.project, owner: owner)
    }

    func testCorruptNativeProjectAndRejectedOperationLeaveDataIntact() async throws {
        let store = try temporaryStore(), owner = UUID(), coordinator = ImagesCoordinator(store: store)
        let corrupt = record(store)
        try store.write(corrupt)
        do { _ = try await coordinator.open(corrupt.id, owner: owner); XCTFail("Opened corrupt native data") } catch {}
        XCTAssertEqual(try store.load(corrupt.id).native, corrupt.native)
        let first = try await coordinator.importPNG(fixturePNG, title: "Reject", owner: owner)
        do { _ = try await coordinator.apply(.resize(0, 4000), expected: first.version); XCTFail("Invalid resize") } catch {}
        let unchanged = try await coordinator.current(first.version.project)
        XCTAssertEqual(unchanged.version, first.version)
        XCTAssertEqual(unchanged.rgba, first.rgba)
        try await coordinator.close(first.version.project, owner: owner)
    }
    func testHistoryAvailabilityStaysWithinNativeBudget() {
        var small = ImagesHistoryBudget()
        let smallBytes = ImagesHistoryBudget.bytes(width: 2, height: 1)
        for _ in 0..<40 { small.record(.invert, before: smallBytes, after: smallBytes) }
        XCTAssertEqual(small.undo.count, 32)
        var large = ImagesHistoryBudget()
        let bytes = ImagesHistoryBudget.bytes(width: 2048, height: 2048)
        for _ in 0..<8 { large.record(.invert, before: bytes, after: bytes) }
        XCTAssertEqual(large.undo.count, 3)
        large.record(.undo, before: bytes, after: bytes)
        XCTAssertEqual(large.undo.count, 2); XCTAssertEqual(large.redo.count, 1)
        large.record(.invert, before: bytes, after: bytes)
        XCTAssertTrue(large.redo.isEmpty)
    }

    func testLiveUpdatesShareTheManualSessionAndFinishOnClose() async throws {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let initial = try await coordinator.importPNG(fixturePNG, title: "Live", owner: owner)
        let stream = await coordinator.updates(initial.version.project)
        var iterator = stream.makeAsyncIterator()
        let received = await iterator.next()
        XCTAssertEqual(received?.version, initial.version)
        let edited = try await coordinator.apply(.invert, expected: initial.version)
        let update = await iterator.next()
        XCTAssertEqual(update?.rgba, edited.rgba)
        XCTAssertEqual(update?.version.session, initial.version.session)
        try await coordinator.close(initial.version.project, owner: owner, saving: false)
        let finished = await iterator.next()
        XCTAssertNil(finished)
    }

    func testWindowDetachSavesAndDestroysSession() async throws {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let first = try await coordinator.importPNG(fixturePNG, title: "Window", owner: owner)
        let edited = try await coordinator.apply(.invert, expected: first.version)
        await coordinator.detach(first.version.project, owner: owner)
        let nextOwner = UUID()
        let reopened = try await coordinator.open(first.version.project, owner: nextOwner)
        XCTAssertNotEqual(reopened.version.session, first.version.session)
        XCTAssertEqual(reopened.rgba, edited.rgba)
        try await coordinator.close(first.version.project, owner: nextOwner)
    }

    func testAgentEditsShareLiveHistoryAndRefreshSavedThumbnail() async throws {
        let store = try temporaryStore(), coordinator = ImagesCoordinator(store:store), owner = UUID()
        let first = try await coordinator.importPNG(fixturePNG, title:"Agent", owner:owner)
        let version = try await coordinator.agentVersion(first.version.project)
        let oldThumbnail = try store.load(first.version.project).thumbnail
        let edited = try await coordinator.agentEdit(first.version.project, revision:first.version.revision,
            commands:[.init(id:"image.adjustments.invert", params:[:])], version:version)
        XCTAssertEqual(edited.version.session, first.version.session)
        XCTAssertTrue(edited.isSaved)
        XCTAssertEqual(edited.agentRevision, edited.version.revision)
        XCTAssertNotEqual(try store.load(first.version.project).thumbnail, oldThumbnail)
        do {
            _ = try await coordinator.agentEdit(first.version.project, revision:edited.version.revision,
                commands:[.init(id:"image.adjustments.invert", params:[:])], version:version)
            XCTFail("Accepted stale version")
        } catch { XCTAssertEqual(error as? ImagesFailure, .stale) }
        let undone = try await coordinator.apply(.undo, expected:edited.version)
        XCTAssertEqual(undone.rgba, first.rgba)
        try await coordinator.close(first.version.project, owner:owner)
    }

    func testAgentVersionRejectsReopenedSessionsAndChangedClosedFiles() async throws {
        let store = try temporaryStore(), coordinator = ImagesCoordinator(store:store), owner = UUID()
        let first = try await coordinator.importPNG(fixturePNG, title:"Versions", owner:owner)
        let oldVersion = try await coordinator.agentVersion(first.version.project)
        try await coordinator.close(first.version.project, owner:owner)
        let reopened = try await coordinator.open(first.version.project, owner:owner)
        XCTAssertEqual(first.version.revision, reopened.version.revision)
        do {
            _ = try await coordinator.agentEdit(first.version.project, revision:1,
                commands:[.init(id:"image.adjustments.invert", params:[:])], version:oldVersion)
            XCTFail("Accepted old session with colliding revision")
        } catch { XCTAssertEqual(error as? ImagesFailure, .stale) }
        try await coordinator.close(first.version.project, owner:owner)
        let closedVersion = try await coordinator.agentVersion(first.version.project)
        let other = try PhotoCraftSession(bytes:fixturePNG)
        _ = try other.apply(json:ImagesOperation.invert.json, expectedRevision:1)
        let replacement = try other.saveNative().bytes
        try other.close()
        try replacement.write(to:file(store, first.version.project))
        do {
            _ = try await coordinator.agentEdit(first.version.project, revision:1,
                commands:[.init(id:"image.adjustments.invert", params:[:])], version:closedVersion)
            XCTFail("Overwrote changed closed file")
        } catch { XCTAssertEqual(error as? ImagesFailure, .stale) }
        XCTAssertEqual(try Data(contentsOf:file(store, first.version.project)), replacement)
    }

    func testAgentPrepareFailureLeavesManualEditsAndCanonicalFileUntouched() async throws {
        let store = try temporaryStore(), coordinator = ImagesCoordinator(store:store), owner = UUID()
        let first = try await coordinator.importPNG(fixturePNG, title:"Failure", owner:owner)
        let manual = try await coordinator.apply(.flipHorizontal, expected:first.version)
        let before = try store.load(first.version.project).native
        let version = try await coordinator.agentVersion(first.version.project)
        do {
            _ = try await coordinator.agentEdit(first.version.project, revision:manual.version.revision,
                commands:[.init(id:"image.adjustments.invert", params:[:]), .init(id:"file.open", params:[:])], version:version)
            XCTFail("Accepted failing edit")
        } catch {}
        let unchanged = try await coordinator.current(first.version.project)
        XCTAssertEqual(unchanged.version, manual.version)
        XCTAssertEqual(unchanged.rgba, manual.rgba)
        XCTAssertFalse(unchanged.isSaved)
        XCTAssertEqual(try store.load(first.version.project).native, before)
        try await coordinator.close(first.version.project, owner:owner)
    }

}
