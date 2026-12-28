import XCTest
import CoreGraphics
@testable import Senko

/// P3 Layers panel: the pure row tree (indent, summary, drop rules), the reorder / rename / group edits on the real
/// engine, and the throttled thumbnail loader.
@MainActor
final class ImagesLayersTests: XCTestCase {
    private func temporaryStore() throws -> ImagesStore {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return ImagesStore(root: root)
    }

    /// A white Background with two pixel layers A (lower) and B (upper, active) above it.
    private func model(_ title: String) async throws -> (ImagesEditorModel, UInt64, UInt64, UInt64) {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title: title, width: 64, height: 64, background: "white", owner: owner)
        let model = ImagesEditorModel(snapshot: initial, owner: owner, coordinator: coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for: .seconds(3600)) }
        addTeardownBlock { try? await coordinator.close(initial.version.project, owner: owner) }
        let background = try XCTUnwrap(model.snapshot.document?.activeLayer)
        await model.run("layer.new.layer")
        let a = try XCTUnwrap(model.snapshot.document?.activeLayer)
        await model.run("layer.new.layer")
        let b = try XCTUnwrap(model.snapshot.document?.activeLayer)
        XCTAssertNil(model.error)
        return (model, background, a, b)
    }
    private func order(_ model: ImagesEditorModel) -> [UInt64] { model.snapshot.document?.flattenedLayers.map(\.id) ?? [] }
    private func steps(_ model: ImagesEditorModel) -> Int { model.snapshot.document?.history.count ?? 0 }
    private func row(_ model: ImagesEditorModel, _ id: UInt64) throws -> Int {
        try XCTUnwrap(model.layerRows.firstIndex { $0.id == id })
    }

    private static let treeJSON = """
    {"name":"Tree","width":10,"height":10,"mode":"RGB","depth":8,"activeLayer":3,"canUndo":false,"canRedo":false,
     "history":["New"],"hasSelection":false,"revision":4,"warnings":[],
     "layers":[
      {"id":5,"name":"Group 1","kind":"Group","visible":true,"opacity":1,"blend":"Pass Through","hasMask":false,
       "selected":false,"expanded":true,"bounds":null,
       "locks":{"all":false,"position":false,"pixels":false,"transparency":false},
       "children":[
        {"id":3,"name":"Sky","kind":"Pixel","visible":true,"opacity":0.6,"blend":"Multiply","hasMask":true,"selected":true,
         "bounds":[0,0,10,4],"locks":{"all":false,"position":false,"pixels":false,"transparency":false}},
        {"id":4,"name":"Tone","kind":"Adjustment","visible":false,"opacity":1,"blend":"Normal","hasMask":false,
         "selected":false,"locks":{"all":false,"position":true,"pixels":false,"transparency":false}}]},
      {"id":2,"name":"Logo","kind":"Type","visible":true,"opacity":1,"blend":"Screen","hasMask":false,"selected":false},
      {"id":1,"name":"Background","kind":"Pixel","visible":true,"opacity":1,"blend":"Normal","hasMask":false,"selected":false,
       "bounds":[0,0,10,10],"locks":{"all":false,"position":true,"pixels":false,"transparency":true}}]}
    """

    /// Final review (carried): the Mask view chips (Image / Mask / Overlay) keep each label on one line, so a word never
    /// breaks ("Im-age", "Over lay", German "Überla-"). In the iPad inspector (300pt panel, 16pt margins) and on a 375pt
    /// phone, every English and German label fits on one line under its icon at the chip's least scale.
    func testMaskViewChipLabelsNeverBreakMidWord() throws {
        let de = try XCTUnwrap(Bundle.main.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)))
        let keys = ["Image", "Mask", "Overlay"]
        let labels = keys + keys.map { de.localizedString(forKey: $0, value: nil, table: nil) }
        XCTAssertEqual(Array(labels.suffix(3)), ["Bild", "Maske", "Überlagern"])
        for row: CGFloat in [300 - 32, 375 - 32] {
            let chip = EditorChipRow.chipWidth(row: row, count: 3)
            for label in labels {
                XCTAssertTrue(EditorChipRow.fitsOneLine(label, chipWidth: chip), "\(label) in \(chip)pt")
            }
        }
        XCTAssertEqual(EditorChipRow.chipWidth(row: 268, count: 3), 84)
        // Too long for any one line at the least scale is reported, not silently wrapped.
        XCTAssertFalse(EditorChipRow.fitsOneLine("Überlagerungsansichtsmodus", chipWidth: 84))
    }

    func testRowsIndentGroupsAndSummariseBlendOpacity() throws {
        let document = try JSONDecoder().decode(ImagesDocument.self, from: Data(Self.treeJSON.utf8))
        XCTAssertEqual(document.layers[0].locks?.position, false)
        XCTAssertEqual(document.layers[0].expanded, true)
        XCTAssertEqual(document.layers[0].children?[0].bounds, [0, 0, 10, 4])
        let rows = ImagesLayerTree.rows(document: document, collapsed: [])
        XCTAssertEqual(rows.map(\.id), [5, 3, 4, 2, 1])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 1, 0, 0])
        XCTAssertEqual(rows.map(\.isGroup), [true, false, false, false, false])
        XCTAssertTrue(rows[0].expanded)
        XCTAssertEqual(rows[0].summary, "Group", "A group's Pass Through is its default, not shown")
        XCTAssertEqual(rows[1].summary, "Pixel · Multiply · 60%")
        XCTAssertEqual(rows[2].summary, "Adjustment")
        XCTAssertEqual(rows[3].summary, "Text · Screen")
        XCTAssertEqual(rows[4].summary, "Pixel")
        XCTAssertEqual(rows.map(\.selected), [false, true, false, false, false])
        XCTAssertEqual(rows.map(\.visible), [true, true, false, true, true])
        XCTAssertEqual(rows.map(\.isBackground), [false, false, false, false, true])
        XCTAssertEqual(rows.map(\.locked), [false, false, true, false, true])
        XCTAssertEqual(rows[1].name, "Sky")
        XCTAssertEqual(rows[1].parent, 5)
        XCTAssertNil(rows[3].parent)

        let collapsed = ImagesLayerTree.rows(document: document, collapsed: [5])
        XCTAssertEqual(collapsed.map(\.id), [5, 2, 1], "A collapsed group hides its children")
        XCTAssertFalse(collapsed[0].expanded)
    }

    /// Rows of `treeJSON` (Group 1 ⊃ Sky, Tone; Logo; Background), 56 pt tall each, stacked from y 0.
    private func treeRows(collapsed: Set<UInt64> = []) throws -> ([ImagesLayerRowModel], [UInt64: CGRect]) {
        let document = try JSONDecoder().decode(ImagesDocument.self, from: Data(Self.treeJSON.utf8))
        let rows = ImagesLayerTree.rows(document: document, collapsed: collapsed)
        var frames: [UInt64: CGRect] = [:]
        for (index, row) in rows.enumerated() { frames[row.id] = CGRect(x: 0, y: CGFloat(index) * 56, width: 300, height: 56) }
        return (rows, frames)
    }

    func testDropTargetSkipsTheDraggedRowAndEntersExpandedGroups() throws {
        var (rows, frames) = try treeRows()
        // Dragging Group 1 (row 0) down: its own frame follows the finger and must not be the target.
        frames[5] = CGRect(x: 0, y: 3 * 56 + 30, width: 300, height: 56)
        let down = try XCTUnwrap(ImagesLayerTree.dropTarget(at: 3 * 56 + 40, frames: frames, rows: rows, moving: 5))
        XCTAssertEqual(down.row, 3); XCTAssertEqual(down.edge, .below)
        XCTAssertEqual(ImagesLayerTree.drop(5, onto: down.row, edge: down.edge, rows: rows)?.position, "below", "Dragging down lands below Logo")
        // Dragging the group down onto the Background's upper half: above it (legal); its lower half is refused by `drop`.
        frames = try treeRows().1
        let above = try XCTUnwrap(ImagesLayerTree.dropTarget(at: 4 * 56 + 10, frames: frames, rows: rows, moving: 5))
        XCTAssertEqual(above.row, 4); XCTAssertEqual(above.edge, .above)
        XCTAssertNotNil(ImagesLayerTree.drop(5, onto: above.row, edge: above.edge, rows: rows))
        let under = try XCTUnwrap(ImagesLayerTree.dropTarget(at: 4 * 56 + 50, frames: frames, rows: rows, moving: 5))
        XCTAssertNil(ImagesLayerTree.drop(5, onto: under.row, edge: under.edge, rows: rows))
        // Just below an expanded group's header is its top: "into", not below its subtree.
        let header = try XCTUnwrap(ImagesLayerTree.dropTarget(at: 50, frames: frames, rows: rows, moving: 2))
        XCTAssertEqual(header.row, 0); XCTAssertEqual(header.edge, .into)
        let middle = try XCTUnwrap(ImagesLayerTree.dropTarget(at: 28, frames: frames, rows: rows, moving: 2))
        XCTAssertEqual(middle.edge, .into)
        // A collapsed group's lower half is below the whole group.
        (rows, frames) = try treeRows(collapsed: [5])
        let collapsed = try XCTUnwrap(ImagesLayerTree.dropTarget(at: 50, frames: frames, rows: rows, moving: 2))
        XCTAssertEqual(collapsed.edge, .below)
        // Past the ends: the nearest row.
        XCTAssertEqual(ImagesLayerTree.dropTarget(at: -40, frames: frames, rows: rows, moving: 2)?.row, 0)
        XCTAssertNil(ImagesLayerTree.dropTarget(at: 10, frames: [:], rows: rows, moving: 2))
    }

    func testMoveUpDownStepOverSiblingsAndHideWhenRefused() throws {
        let (rows, _) = try treeRows()
        func index(_ id: UInt64) -> Int { rows.firstIndex { $0.id == id }! }
        // Group 1 steps down over Logo (below its subtree), not into its own first child.
        XCTAssertEqual(ImagesLayerTree.moveDown(5, rows: rows)?.row, index(2))
        XCTAssertEqual(ImagesLayerTree.moveDown(5, rows: rows)?.edge, .below)
        XCTAssertNil(ImagesLayerTree.moveUp(5, rows: rows), "Already the top")
        // Logo steps up over the whole group; down is the Background (refused).
        XCTAssertEqual(ImagesLayerTree.moveUp(2, rows: rows)?.row, index(5))
        XCTAssertEqual(ImagesLayerTree.moveUp(2, rows: rows)?.edge, .above)
        XCTAssertNil(ImagesLayerTree.moveDown(2, rows: rows))
        // Inside the group: Sky ↔ Tone only; neither leaves the group.
        XCTAssertEqual(ImagesLayerTree.moveDown(3, rows: rows)?.row, index(4))
        XCTAssertNil(ImagesLayerTree.moveUp(3, rows: rows))
        XCTAssertEqual(ImagesLayerTree.moveUp(4, rows: rows)?.row, index(3), "A position-locked layer may restack (the engine decides)")
        XCTAssertNil(ImagesLayerTree.moveDown(4, rows: rows))
        // The Background never moves.
        XCTAssertNil(ImagesLayerTree.moveUp(1, rows: rows))
    }

    func testIllegalReorderIsRefusedWithoutChange() async throws {
        let (model, background, a, b) = try await model("Illegal reorder")
        // A group holding a nested group holding A: G ⊃ G2 ⊃ A.
        await model.run("layer.groupLayers", ["layer": .number(Double(a))])
        let g2 = try XCTUnwrap(model.snapshot.document?.activeLayer)
        await model.run("layer.groupLayers", ["layer": .number(Double(g2))])
        let g = try XCTUnwrap(model.snapshot.document?.activeLayer)
        XCTAssertNil(model.error)
        let rows = model.layerRows
        XCTAssertEqual(rows.first { $0.id == a }?.depth, 2)
        XCTAssertTrue(rows.first { $0.id == background }?.isBackground == true)

        let revision = model.snapshot.version.revision, history = steps(model), before = order(model)
        // Into (or beside) its own descendant.
        XCTAssertNil(ImagesLayerTree.drop(g, onto: try row(model, g2), edge: .into, rows: rows))
        XCTAssertNil(ImagesLayerTree.drop(g, onto: try row(model, a), edge: .above, rows: rows))
        // The Background never moves, and nothing goes under it.
        XCTAssertNil(ImagesLayerTree.drop(background, onto: try row(model, b), edge: .above, rows: rows))
        XCTAssertNil(ImagesLayerTree.drop(b, onto: try row(model, background), edge: .below, rows: rows))
        // Onto itself, into a non-group, or out of range.
        XCTAssertNil(ImagesLayerTree.drop(b, onto: try row(model, b), edge: .above, rows: rows))
        XCTAssertNil(ImagesLayerTree.drop(b, onto: try row(model, a), edge: .into, rows: rows))
        XCTAssertNil(ImagesLayerTree.drop(b, onto: rows.count, edge: .above, rows: rows))
        // A no-op (already right there) is no step either.
        XCTAssertNil(ImagesLayerTree.drop(b, onto: try row(model, g), edge: .above, rows: rows))

        for (moving, target, edge) in [(g, g2, ImagesLayerDropEdge.into), (background, b, .above), (b, background, .below), (b, b, .above)] {
            let moved = await model.reorderLayer(moving, onto: try row(model, target), edge: edge)
            XCTAssertFalse(moved)
        }
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.version.revision, revision, "A refused drop runs nothing")
        XCTAssertEqual(steps(model), history)
        XCTAssertEqual(order(model), before)
    }

    func testReorderAboveBelowIntoRunsOneStep() async throws {
        let (model, background, a, b) = try await model("Reorder")
        XCTAssertEqual(order(model), [b, a, background])
        var history = steps(model)
        // A above B.
        var moved = await model.reorderLayer(a, onto: try row(model, b), edge: .above)
        XCTAssertTrue(moved); XCTAssertNil(model.error)
        XCTAssertEqual(order(model), [a, b, background])
        XCTAssertEqual(steps(model), history + 1); history += 1
        // A back below B.
        moved = await model.reorderLayer(a, onto: try row(model, b), edge: .below)
        XCTAssertTrue(moved)
        XCTAssertEqual(order(model), [b, a, background])
        XCTAssertEqual(steps(model), history + 1); history += 1
        // B into a new group (made from A).
        await model.run("layer.groupLayers", ["layer": .number(Double(a))])
        let group = try XCTUnwrap(model.snapshot.document?.activeLayer)
        history = steps(model)
        moved = await model.reorderLayer(b, onto: try row(model, group), edge: .into)
        XCTAssertTrue(moved)
        XCTAssertEqual(steps(model), history + 1)
        let children = model.snapshot.document?.layers.first { $0.id == group }?.children?.map(\.id)
        XCTAssertEqual(children, [b, a], "Into puts it at the top of the group")
        XCTAssertEqual(model.layerRows.first { $0.id == b }?.depth, 1)
        // Collapsing is panel state: no engine step.
        model.toggleCollapsed(group)
        XCTAssertEqual(model.layerRows.map(\.id), [group, background])
        XCTAssertEqual(steps(model), history + 1)
        model.toggleCollapsed(group)
        XCTAssertEqual(model.layerRows.count, 4)
    }

    func testRenameTrimsAndRefusesEmpty() async throws {
        let (model, _, a, _) = try await model("Rename")
        let history = steps(model)
        var renamed = await model.renameLayer(a, to: "  Sky photo \n")
        XCTAssertTrue(renamed); XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.document?.flattenedLayers.first { $0.id == a }?.name, "Sky photo")
        XCTAssertEqual(steps(model), history + 1)
        let revision = model.snapshot.version.revision
        for text in ["", "   ", "\n", "Sky photo", " Sky photo "] {
            renamed = await model.renameLayer(a, to: text)
            XCTAssertFalse(renamed, "\(text.debugDescription) is refused (empty, or the same name)")
        }
        XCTAssertEqual(model.snapshot.version.revision, revision)
        XCTAssertEqual(model.snapshot.document?.flattenedLayers.first { $0.id == a }?.name, "Sky photo")
        XCTAssertEqual(ImagesLayerTree.renamed("  Sea ", from: "Sky"), "Sea")
        XCTAssertNil(ImagesLayerTree.renamed(" \t", from: "Sky"))
    }

    func testAddMenuAdjustmentKindsExistAndThumbnailsAreReadOnly() async throws {
        let (model, background, a, _) = try await model("Add menu")
        model.commands = try await model.coordinator.commands(model.id)
        XCTAssertEqual(ImagesLayersPanel.adjustments.map(\.kind),
                       ["curves", "levels", "hueSaturation", "brightnessContrast", "exposure", "vibrance", "blackWhite", "invert"])
        for item in ImagesLayersPanel.adjustments {
            XCTAssertTrue(model.commands.contains { $0.id == "layer.newAdjustmentLayer.\(item.kind)" }, item.kind)
        }
        let count = model.snapshot.document?.flattenedLayers.count ?? 0
        await model.run("layer.newAdjustmentLayer.curves")
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.document?.flattenedLayers.count, count + 1)
        // A thumbnail is a read: no revision or history change.
        let revision = model.snapshot.version.revision, history = steps(model)
        let frame = try await model.coordinator.layerThumbnail(background, size: 32, expected: model.snapshot.version)
        XCTAssertEqual(frame.width, 32); XCTAssertEqual(frame.height, 32)
        XCTAssertEqual(frame.rgba.count, 32 * 32 * 4)
        _ = try await model.coordinator.layerThumbnail(a, size: 32, expected: model.snapshot.version)
        await model.refresh()
        XCTAssertEqual(model.snapshot.version.revision, revision)
        XCTAssertEqual(steps(model), history)
    }

    /// A row drag holds the autosave on its own: ending it (or its panel disappearing, which ends it) releases only its
    /// hold, never a canvas gesture's, and the countdown restarts once nothing holds it.
    func testLayerDragHoldIsReleasedOnEndAndIndependentOfCanvasGestures() async throws {
        actor ManualClock {
            private var waiters: [CheckedContinuation<Void, Never>] = []
            private(set) var requests = 0
            func sleep() async { requests += 1; await withCheckedContinuation { waiters.append($0) } }
            func fire() { let parked = waiters; waiters = []; parked.forEach { $0.resume() } }
            var pending: Int { waiters.count }
        }
        let clock = ManualClock()
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title: "Drag hold", width: 16, height: 12, owner: owner)
        let model = ImagesEditorModel(snapshot: initial, owner: owner, coordinator: coordinator)
        addTeardownBlock { try? await coordinator.close(initial.version.project, owner: owner) }
        model.autosaveSleep = { _ in await clock.sleep() }
        func until(_ condition: () async -> Bool) async {
            for _ in 0..<500 { if await condition() { return }; try? await Task.sleep(for: .milliseconds(10)) }
        }
        await model.apply(.invert)
        await until { await clock.pending == 1 }
        // A drag starts, then a canvas gesture; the countdown elapses: no save.
        model.layerDragBegan()
        model.gestureBegan()
        await clock.fire()
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(model.snapshot.isSaved)
        // The panel disappears mid-drag (its cleanup ends the drag): the canvas still holds the autosave.
        model.layerDragEnded()
        XCTAssertFalse(model.layerDragActive)
        XCTAssertTrue(model.gestureActive, "Ending a row drag never releases a canvas gesture")
        try? await Task.sleep(for: .milliseconds(100))
        let held = await clock.requests
        XCTAssertEqual(held, 1, "No countdown while the canvas gesture holds")
        // Ending twice is harmless; the canvas gesture's end restarts the countdown, which saves.
        model.layerDragEnded()
        model.gestureEnded()
        await until { await clock.pending == 1 }
        await clock.fire()
        await until { model.snapshot.isSaved }
        XCTAssertTrue(model.snapshot.isSaved)
        // A drag alone, released (as on disappearance), restarts the countdown too.
        await model.apply(.invert)
        await until { await clock.pending == 1 }
        model.layerDragBegan()
        await clock.fire()
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(model.snapshot.isSaved, "The drag holds the autosave")
        model.layerDragEnded()
        await until { await clock.pending == 1 }
        let pending = await clock.pending
        XCTAssertEqual(pending, 1, "Released: a new countdown")
    }

    func testThumbnailLoaderCachesAndThrottles() async throws {
        final class Fake {
            var calls: [(UInt64, UInt64)] = []
            var inFlight = 0, maxInFlight = 0
        }
        let fake = Fake()
        let pixel = try XCTUnwrap(ImagesRaster.cgImage(bytes: Data([255, 0, 0, 255]), width: 1, height: 1))
        let loader = ImagesThumbnails { id, revision in
            fake.calls.append((id, revision))
            fake.inFlight += 1; fake.maxInFlight = max(fake.maxInFlight, fake.inFlight)
            try? await Task.sleep(for: .milliseconds(5))
            fake.inFlight -= 1
            return pixel
        }
        func settle() async {
            for _ in 0..<400 where !loader.isIdle { try? await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(loader.isIdle)
        }
        let all = Array(UInt64(1)...120), visible = Array(all[10..<18])
        loader.request(visible, revision: 1)
        await settle()
        XCTAssertEqual(fake.calls.map(\.0), visible, "Only the visible rows render, in order")
        XCTAssertEqual(fake.maxInFlight, 1, "One render at a time")
        XCTAssertNotNil(loader.thumbnail(for: 12))
        XCTAssertNil(loader.thumbnail(for: 50))
        // Same revision: cached.
        loader.request(visible, revision: 1)
        await settle()
        XCTAssertEqual(fake.calls.count, 8)
        // A new revision renders again (the old image shows meanwhile).
        loader.request(visible, revision: 2)
        XCTAssertNotNil(loader.thumbnail(for: 12))
        await settle()
        XCTAssertEqual(fake.calls.count, 16)
        XCTAssertTrue(fake.calls.suffix(8).allSatisfy { $0.1 == 2 })
        // Newest request first: a scroll replaces the queue; only the render already running finishes.
        fake.calls.removeAll()
        loader.request(Array(all[0..<8]), revision: 3)
        for _ in 0..<400 where fake.calls.isEmpty { try? await Task.sleep(for: .milliseconds(1)) }
        loader.request(Array(all[100..<108]), revision: 3)
        await settle()
        XCTAssertEqual(fake.calls.count, 9, "\(fake.calls.map(\.0))")
        XCTAssertEqual(fake.calls.first?.0, all[0])
        XCTAssertEqual(Array(fake.calls.map(\.0).dropFirst()), Array(all[100..<108]))
        XCTAssertEqual(fake.maxInFlight, 1)
        // Reset (another canvas) forgets everything.
        loader.reset()
        XCTAssertNil(loader.thumbnail(for: 101))
    }

    // MARK: Rename lifecycle (final review I1, M4) and drops by id (I3), thumbnails pruned (M10)

    private func name(_ model: ImagesEditorModel, _ id: UInt64) -> String? {
        model.snapshot.document?.flattenedLayers.first { $0.id == id }?.name
    }
    /// Opens a rename of `id` with `typed` in its field (the panel's live text), in typing mode.
    private func typing(_ model: ImagesEditorModel, _ id: UInt64, _ typed: String) {
        let panel = UUID()
        model.beginLayerRename(id, name: name(model, id) ?? "", owner: panel)
        model.layerRenameSource = (panel, { typed })
        model.textEditing = true
    }

    /// Undo with a name being typed drops it (applied after, it would be a new step that wipes the redo).
    func testUndoDropsAnOpenRename() async throws {
        let (model, _, _, b) = try await model("Rename undo")
        await model.run("layer.setProps", ["layer": .number(Double(b)), "opacity": .number(0.5)])
        typing(model, b, "Typed")
        await model.apply(.undo)
        XCTAssertNil(model.layerRename); XCTAssertFalse(model.textEditing)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNotEqual(name(model, b), "Typed")
        XCTAssertTrue(model.snapshot.canRedo, "The redo step survives")
    }

    /// A History jump drops it too, and the redo steps it would have wiped stay.
    func testHistoryJumpDropsAnOpenRename() async throws {
        let (model, _, _, b) = try await model("Rename jump")
        typing(model, b, "Typed")
        await model.jumpHistory(to: 1)
        XCTAssertNil(model.error)
        XCTAssertNil(model.layerRename); XCTAssertFalse(model.textEditing)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(model.snapshot.document?.redoHistory?.isEmpty ?? true, "The redo steps survive")
    }

    /// Its layer going away (an agent's delete, a merge) ends the rename with nothing run.
    func testRenameEndsWhenItsLayerIsGone() async throws {
        let (model, _, a, b) = try await model("Rename gone")
        typing(model, a, "Typed")
        // Another writer selects A and deletes it (not the panel's Delete, which handles its own rename).
        await model.run("layer.select", ["layer": .number(Double(a))])
        XCTAssertEqual(model.layerRename?.id, a, "Still there: still open")
        let history = steps(model)
        await model.run("layer.delete")
        XCTAssertNil(model.error)
        XCTAssertFalse(order(model).contains(a))
        XCTAssertNil(model.layerRename); XCTAssertFalse(model.textEditing)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(steps(model), history + 1, "Only the delete")
        XCTAssertTrue(order(model).contains(b))
    }

    /// Another canvas (a Smart Object's contents): its layer ids are other layers, so the rename ends.
    func testRenameEndsOnAnotherCanvas() async throws {
        let (model, _, _, _) = try await model("Rename canvas")
        await model.run("edit.fill", ["color": .string("#ff0000")])
        await model.run("layer.smartObjects.convertToSmartObject")
        let smart = try XCTUnwrap(model.snapshot.document?.activeLayer)
        XCTAssertNil(model.error)
        typing(model, smart, "Typed")
        let next = try await model.coordinator.run(.init(id: "layer.smartObjects.editContents"), expected: model.snapshot.version)
        model.receive(next)
        XCTAssertNil(model.layerRename); XCTAssertFalse(model.textEditing)
    }

    /// Leaving the foreground applies what is typed (one step), then saves.
    func testBackgroundCommitsAnOpenRename() async throws {
        let (model, _, _, b) = try await model("Rename background")
        let history = steps(model)
        typing(model, b, "Sky")
        await model.enteredBackground()
        XCTAssertEqual(name(model, b), "Sky")
        XCTAssertEqual(steps(model), history + 1)
        XCTAssertNil(model.layerRename); XCTAssertFalse(model.textEditing)
        XCTAssertTrue(model.snapshot.isSaved)
    }

    /// An image command (rotate, flip, resize, invert) applies the name being typed first; only Undo/Redo drop it.
    func testImageCommandCommitsAnOpenRename() async throws {
        let (model, _, _, b) = try await model("Rename flip")
        let history = steps(model)
        typing(model, b, "Typed")
        await model.apply(.flipHorizontal)
        XCTAssertNil(model.error)
        XCTAssertEqual(name(model, b), "Typed")
        XCTAssertNil(model.layerRename); XCTAssertFalse(model.textEditing)
        XCTAssertEqual(steps(model), history + 2, "The rename, then the flip")
    }

    /// Backgrounding while other work runs: the rename waits its turn and lands as exactly one step.
    func testBackgroundWhileBusyCommitsOnce() async throws {
        let (model, _, _, b) = try await model("Rename busy background")
        let history = steps(model)
        typing(model, b, "Sky")
        model.busy = true
        let background = Task { await model.enteredBackground() }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNotEqual(name(model, b), "Sky", "Nothing runs while busy")
        model.busy = false
        await background.value
        XCTAssertEqual(name(model, b), "Sky")
        XCTAssertEqual(steps(model), history + 1)
        XCTAssertNil(model.layerRename)
    }

    /// Done (close) applies it before the image closes (iOS's Back).
    func testCloseCommitsAnOpenRename() async throws {
        let (model, _, _, b) = try await model("Rename close")
        typing(model, b, "Sea")
        let project = model.id
        let closed = await model.close()
        XCTAssertTrue(closed)
        XCTAssertNil(model.layerRename)
        let reopened = try await model.coordinator.open(project, owner: UUID())
        XCTAssertEqual(reopened.document?.flattenedLayers.first { $0.id == b }?.name, "Sea")
    }

    /// Beginning a rename of another layer applies the open one (with what its panel shows) first.
    func testBeginOverBeginCommitsThePreviousRename() async throws {
        let (model, _, a, b) = try await model("Rename twice")
        let history = steps(model)
        typing(model, b, "First")
        model.beginLayerRename(a, name: name(model, a) ?? "", owner: UUID())
        XCTAssertEqual(model.layerRename?.id, a)
        for _ in 0..<40 where name(model, b) != "First" { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(name(model, b), "First")
        XCTAssertEqual(steps(model), history + 1)
        XCTAssertEqual(model.layerRename?.id, a, "The new rename stays open")
        XCTAssertTrue(model.textEditing, "The editor stays in typing mode for the new rename")
    }

    /// Delete: a rename of the layer going away is dropped; one of another layer is applied first.
    func testDeleteDropsOrCommitsAnOpenRename() async throws {
        let (model, _, a, b) = try await model("Rename delete")
        var history = steps(model)
        typing(model, b, "Gone")
        await model.deleteActiveLayer()
        XCTAssertNil(model.error)
        XCTAssertFalse(order(model).contains(b))
        XCTAssertNil(model.layerRename); XCTAssertFalse(model.textEditing)
        XCTAssertEqual(steps(model), history + 1, "Only the delete")
        // A new layer C is active; a rename of A (another layer) is applied before C goes.
        await model.run("layer.new.layer")
        let c = try XCTUnwrap(model.snapshot.document?.activeLayer)
        history = steps(model)
        typing(model, a, "Kept")
        await model.menuAction(.delete)
        XCTAssertNil(model.error)
        XCTAssertEqual(name(model, a), "Kept")
        XCTAssertFalse(order(model).contains(c))
        XCTAssertEqual(steps(model), history + 2)
    }

    /// A grace timer from an earlier hand-over never commits a later one (only the latest release's timer counts).
    func testStaleGraceTimerDoesNotCommit() async throws {
        let (model, _, _, b) = try await model("Rename grace")
        model.layerRenameGrace = .milliseconds(150)
        let one = UUID(), two = UUID()
        model.beginLayerRename(b, name: name(model, b) ?? "", owner: one)
        model.releaseLayerRename(one, draft: "Sky")          // timer 1
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.claimLayerRename(two))
        model.releaseLayerRename(two, draft: "Sky")          // timer 2, due 150ms from now
        try await Task.sleep(for: .milliseconds(80))         // timer 1 is past due here
        XCTAssertNotNil(model.layerRename, "The first hand-over's timer committed nothing")
        XCTAssertTrue(model.claimLayerRename(one))           // taken back before timer 2: nothing commits
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.layerRename?.draft, "Sky")
        XCTAssertNotEqual(name(model, b), "Sky")
    }

    /// A drop is carried by the target's id: re-resolved against the rows on release, refused when the target is gone or
    /// the image is no longer the one the drag began on, unless that change was the drag's own rename (adopted).
    func testDropByIdReresolvesAndRefusesStale() async throws {
        let (model, background, a, b) = try await model("Drop by id")
        let began = model.snapshot.version
        // Rows shift under the drag (a new top layer): the id still names B.
        await model.run("layer.new.layer")
        let c = try XCTUnwrap(model.snapshot.document?.activeLayer)
        XCTAssertNil(ImagesLayerTree.release(a, target: b, edge: .above, rows: model.layerRows, began: began, now: model.snapshot.version),
                     "The image changed since the drag began")
        var moved = await model.reorderLayer(a, target: b, edge: .above, began: began)
        XCTAssertFalse(moved)
        XCTAssertEqual(order(model), [c, b, a, background])
        moved = await model.reorderLayer(a, target: b, edge: .above, began: model.snapshot.version)
        XCTAssertTrue(moved)
        XCTAssertEqual(order(model), [c, a, b, background])
        // A target no longer shown is refused.
        XCTAssertNil(ImagesLayerTree.release(a, target: 999, edge: .above, rows: model.layerRows,
                                             began: model.snapshot.version, now: model.snapshot.version))
        // The drag's own rename (committed as it started) is adopted; anything else is not.
        let start = model.snapshot.version
        let edit = await model.renameLayerEdit(b, to: "Renamed")
        let own = try XCTUnwrap(edit)
        XCTAssertEqual(own.ranFrom, start)
        XCTAssertEqual(ImagesLayerTree.adopt(start, own: own), model.snapshot.version)
        XCTAssertEqual(ImagesLayerTree.adopt(start, own: nil), start)
        let other = ImagesOwnEdit(ranFrom: model.snapshot.version, produced: model.snapshot.version)
        XCTAssertEqual(ImagesLayerTree.adopt(start, own: other), start)
        moved = await model.reorderLayer(b, target: c, edge: .above, began: ImagesLayerTree.adopt(start, own: own))
        XCTAssertTrue(moved)
        XCTAssertEqual(order(model).first, b)
    }

    /// Deleted layers drop out of the thumbnail cache (Android's retain).
    func testDeletedLayersLeaveTheThumbnailCache() async throws {
        let (model, background, a, b) = try await model("Thumbs prune")
        model.thumbnails.request([background, a, b], revision: model.snapshot.version.revision)
        for _ in 0..<100 where !model.thumbnails.isIdle { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.thumbnails.cachedLayers, [background, a, b])
        await model.run("layer.delete")
        XCTAssertNil(model.error)
        XCTAssertEqual(model.thumbnails.cachedLayers, [background, a])
    }

    // MARK: P4 carry-overs

    /// The phone's Layers panel (its header, Blend + Opacity, the rows, the icon toolbar) and the space over it take at
    /// most 45% of the window, and show three rows where they fit in that, one whole row always; the canvas keeps the rest,
    /// never under 30% of the editor (a landscape phone, the keyboard up for Ask: there the rows give way).
    func testPhoneLayersPanelLeavesCanvasRoom() {
        let strip = StudioShellMetrics.strip, bar = ShellMetrics.bar
        func panel(_ editor: CGFloat, window: CGFloat? = nil) -> CGFloat {
            ImagesLayersPanel.phoneMaxHeight(editor: editor, strip: strip, window: window ?? editor + bar)
        }
        // Ordinary phones under the status bar, 34 pt of it the home indicator's: three rows.
        for window: CGFloat in [844 - 47, 852 - 59, 956 - 62] {
            let panel = panel(window - 34 - bar, window: window)
            XCTAssertLessThanOrEqual(panel + ImagesLayersPanel.canvasSurround, window * 0.45 + 0.01, "\(window)")
            XCTAssertGreaterThanOrEqual(ImagesLayersPanel.phoneRowsShown(panel: panel), 3, "\(window): three rows in view")
        }
        // iPhone Duo folded: three rows would take the panel past its share, so the third scrolls.
        let window: CGFloat = 678, editor = window - 34 - bar, duo = panel(editor, window: window)
        XCTAssertLessThanOrEqual(duo + ImagesLayersPanel.canvasSurround, window * 0.45 + 0.01)
        XCTAssertGreaterThanOrEqual(editor - strip - duo - ImagesLayersPanel.canvasSurround, window * 0.3, "the picture")
        XCTAssertEqual(ImagesLayersPanel.phoneRowsShown(panel: duo), 2)
        // Short editors (a landscape phone about 320 tall, a portrait one with the keyboard up, a small window): the canvas
        // keeps 30% at least and the rows drop below three, never below one.
        for editor: CGFloat in [320, 380, 480] {
            XCTAssertGreaterThanOrEqual(editor - panel(editor) - strip, editor * 0.3 - 0.01, "\(editor): canvas")
            XCTAssertGreaterThanOrEqual(ImagesLayersPanel.phoneRowsMaxHeight(editor: editor, strip: strip, window: editor + bar), ImagesLayersPanel.rowHeight)
        }
        XCTAssertLessThan(ImagesLayersPanel.phoneRowsShown(panel: panel(320)), 3)
        // A tall one stops at the editor's share: the canvas gets the rest.
        XCTAssertEqual(panel(1200), 1200 * 0.45, accuracy: 0.01)
    }

    /// A group's Blend menu lists Pass Through first (its default) and picking it sets the group back; other layers never
    /// get it. Android twin: groupBlendOffersPassThrough.
    func testGroupBlendOffersPassThrough() async throws {
        let group = ImagesBlendMode.menu(group: true)
        XCTAssertEqual(group.first?.layer, "Pass Through")
        XCTAssertNil(group.first?.brush)
        XCTAssertEqual(group.dropFirst().map(\.id), ImagesBlendMode.all.map(\.id))
        XCTAssertEqual(ImagesBlendMode.menu(group: false).map(\.id), ImagesBlendMode.all.map(\.id))
        // The shared settable list stays as it is (blend-modes.json): Pass Through is a group's only.
        XCTAssertNil(ImagesBlendMode.forLayer("Pass Through"))

        let (model, _, a, _) = try await model("Pass Through")
        await model.run("layer.groupLayers", ["layer": .number(Double(a))])
        let id = try XCTUnwrap(model.snapshot.document?.activeLayer)
        await model.run("layer.setProps", ["blend": .string("Multiply")])
        XCTAssertEqual(model.snapshot.document?.layers.first { $0.id == id }?.blend, "Multiply")
        let pass = try XCTUnwrap(ImagesBlendMode.menu(group: true).first)
        await model.run("layer.setProps", ["blend": .string(pass.layer)])
        XCTAssertNil(model.error)
        XCTAssertEqual(model.snapshot.document?.layers.first { $0.id == id }?.blend, "Pass Through")
    }
}
