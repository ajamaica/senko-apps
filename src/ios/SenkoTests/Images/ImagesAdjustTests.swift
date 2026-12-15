import XCTest
import CoreGraphics
@testable import Senko

/// Adjust's session: dial values and a look stay pending (shown through the staged preview) until one "Adjust" commit.
/// The pure rules first (Android twin: ImagesAdjustTest), then the model's commit sites through the real engine.
@MainActor
final class ImagesAdjustTests: XCTestCase {
    // MARK: Pure rules

    func testStepsLookFirstThenDialsInTableOrderSkippingNeutral() {
        var v = ImagesAdjustValues(); v.look = .warm
        v[.sharpen] = 40; v[.saturation] = -10; v[.contrast] = 20; v[.exposure] = 0.5
        let steps = ImagesAdjustRules.steps(v)
        XCTAssertEqual(steps.map(\.id), ["image.adjustments.photoFilter", "image.adjustments.exposure",
            "image.adjustments.brightnessContrast", "image.adjustments.hueSaturation", "filter.sharpen.unsharpMask"])
        XCTAssertEqual(steps[0].params, ["filter": .string("warming85"), "density": .number(25)])
        XCTAssertEqual(steps[1].params, ["exposure": .number(0.5)])
        XCTAssertEqual(steps[2].params, ["brightness": .number(0), "contrast": .number(20)])
        XCTAssertEqual(steps[3].params, ["saturation": .number(-10)])
        XCTAssertEqual(steps[4].params, ["amount": .number(40)])
    }

    func testNeutralValuesProduceNoSteps() { XCTAssertTrue(ImagesAdjustRules.steps(ImagesAdjustValues()).isEmpty) }

    func testSharpenZeroIsSkippedAndVibranceIsItsOwnStep() {
        var v = ImagesAdjustValues(); v[.sharpen] = 0; v[.vibrance] = 30
        XCTAssertEqual(ImagesAdjustRules.steps(v).map(\.id), ["image.adjustments.vibrance"])
    }

    func testLooks() {
        XCTAssertEqual(ImagesAdjustRules.lookSteps(.cool).first?.params, ["filter": .string("cooling80"), "density": .number(25)])
        XCTAssertEqual(ImagesAdjustRules.lookSteps(.mono).map(\.id), ["image.adjustments.blackWhite"])
        XCTAssertTrue(ImagesAdjustRules.lookSteps(.mono)[0].params.isEmpty && ImagesAdjustRules.lookSteps(.none).isEmpty)
    }

    func testRangesClampAndRound() {
        var v = ImagesAdjustValues()
        let cases: [(ImagesAdjustDial, Double, Double)] = [(.exposure, 9, 3), (.exposure, -9, -3), (.exposure, 0.52, 0.5),
            (.brightness, 200, 150), (.brightness, -200, -150), (.contrast, -80, -50), (.contrast, 300, 100),
            (.saturation, -101, -100), (.vibrance, 101, 100), (.sharpen, -5, 0), (.sharpen, 500, 200)]
        for (dial, input, expected) in cases { v[dial] = input; XCTAssertEqual(v[dial], expected, accuracy: 1e-9, "\(dial)") }
    }

    func testDialTable() {
        XCTAssertEqual(ImagesAdjustDial.allCases, [.exposure, .brightness, .contrast, .saturation, .vibrance, .sharpen])
        XCTAssertEqual(ImagesAdjustDial.exposure.range, -3...3); XCTAssertEqual(ImagesAdjustDial.exposure.step, 0.05)
        XCTAssertEqual(ImagesAdjustDial.brightness.range, -150...150); XCTAssertEqual(ImagesAdjustDial.contrast.range, -50...100)
        XCTAssertEqual(ImagesAdjustDial.saturation.range, -100...100); XCTAssertEqual(ImagesAdjustDial.vibrance.range, -100...100)
        XCTAssertEqual(ImagesAdjustDial.sharpen.range, 0...200)
        XCTAssertEqual(ImagesAdjustDial.allCases.filter { !$0.twoSided }, [.sharpen])
        XCTAssertEqual(ImagesAdjustDial.allCases.filter { $0.step != 1 }, [.exposure])
        XCTAssertEqual(ImagesAdjustLook.allCases, [.none, .warm, .cool, .mono])
        XCTAssertEqual(ImagesAdjustRules.historyLabel, "Adjust")
        // A rounded value near zero is neutral (no -0 step).
        var v = ImagesAdjustValues(); v[.exposure] = -0.01
        XCTAssertTrue(v.isNeutral)
    }

    func testUndoResetsPendingAndRedoWaits() {
        var s = ImagesAdjustSession(); s.set(.exposure, to: 1)
        XCTAssertFalse(s.redoEnabled(canRedo: true)); XCTAssertTrue(s.undo()); XCTAssertFalse(s.isPending)
        XCTAssertFalse(s.undo()); XCTAssertTrue(s.redoEnabled(canRedo: true)); XCTAssertFalse(s.redoEnabled(canRedo: false))
    }

    func testTakeEmptiesTheSessionOnce() {
        var s = ImagesAdjustSession(); s.setLook(.mono)
        XCTAssertEqual(s.take()?.count, 1); XCTAssertNil(s.take()); XCTAssertFalse(s.isPending)
    }

    func testRestoreOnlyIntoANeutralSession() {
        var s = ImagesAdjustSession(); s.set(.contrast, to: 30); s.active = .contrast
        let taken = s.values
        XCTAssertNotNil(s.take())
        s.restore(taken)
        XCTAssertEqual(s.values, taken); XCTAssertEqual(s.active, .contrast)
        // Values set since the take win over the restore.
        _ = s.take(); s.set(.vibrance, to: 10)
        s.restore(taken)
        XCTAssertEqual(s.values[.vibrance], 10); XCTAssertEqual(s.values[.contrast], 0)
    }

    func testEligibility() {
        func locks(all: Bool = false, pixels: Bool = false) -> ImagesDocument.Layer.Locks { .init(all: all, position: false, pixels: pixels, transparency: false) }
        XCTAssertTrue(ImagesAdjustRules.eligible(kind: "Pixel", locks: locks()) && ImagesAdjustRules.eligible(kind: "Pixel", locks: nil))
        for kind in ["Type", "Shape", "Group", "Adjustment", "Smart Object", "Fill"] { XCTAssertFalse(ImagesAdjustRules.eligible(kind: kind, locks: locks())) }
        XCTAssertFalse(ImagesAdjustRules.eligible(kind: nil, locks: nil))
        XCTAssertFalse(ImagesAdjustRules.eligible(kind: "Pixel", locks: locks(pixels: true)) || ImagesAdjustRules.eligible(kind: "Pixel", locks: locks(all: true)))
        // The reason the panel shows.
        XCTAssertNil(ImagesAdjustRules.blocked(kind: "Pixel", locks: locks()))
        XCTAssertEqual(ImagesAdjustRules.blocked(kind: nil, locks: nil), .noLayer)
        XCTAssertEqual(ImagesAdjustRules.blocked(kind: "Type", locks: locks()), .notPixels)
        XCTAssertEqual(ImagesAdjustRules.blocked(kind: "Pixel", locks: locks(all: true)), .locked)
        XCTAssertEqual(ImagesAdjustRules.blocked(kind: "Pixel", locks: locks(pixels: true)), .locked)
    }

    func testLargeImageDialDragRendersOnlyOnRelease() async throws {
        var renders = 0
        let preview = ImagesStagedPreview { _, _ in
            renders += 1
            let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return try XCTUnwrap(context.makeImage())
        }
        func settle() async { for _ in 0..<20 { await Task.yield(); try? await Task.sleep(for: .milliseconds(5)) } }
        let steps = ImagesAdjustRules.steps({ var v = ImagesAdjustValues(); v[.exposure] = 1; return v }()).map(\.stagedStep)
        preview.request(steps, revision: 1, pixels: 12_000_001, final: false)
        await settle()
        XCTAssertEqual(renders, 0)
        preview.request(steps, revision: 1, pixels: 12_000_001, final: true)
        await settle()
        XCTAssertEqual(renders, 1)
        preview.request(steps, revision: 1, pixels: 12_000_000, final: false)
        await settle()
        XCTAssertEqual(renders, 2)
    }

    // MARK: Model (real engine)

    private func temporaryStore() throws -> ImagesStore {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return ImagesStore(root: root)
    }

    /// A 64 × 64 image with one painted pixel layer (`twoLayers`: a second painted one above it, active).
    private func adjustModel(_ title: String, twoLayers: Bool = false) async throws -> (ImagesEditorModel, ImagesCoordinator) {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title: title, width: 64, height: 64, owner: owner)
        let model = ImagesEditorModel(snapshot: initial, owner: owner, coordinator: coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for: .seconds(3600)) }
        addTeardownBlock { try? await coordinator.close(initial.version.project, owner: owner) }
        await model.run("edit.fill", ["color": .string("#806040")])
        if twoLayers {
            await model.run("layer.new.layer")
            await model.run("select.rect", ["x": .number(8), "y": .number(8), "width": .number(16), "height": .number(16)])
            await model.run("edit.fill", ["color": .string("#2060a0")])
            await model.run("select.deselect")
        }
        XCTAssertNil(model.error)
        XCTAssertTrue(model.adjustEligible, "\(String(describing: model.snapshot.document?.active?.kind))")
        return (model, coordinator)
    }

    private func history(_ model: ImagesEditorModel) -> [String] { model.snapshot.document?.history ?? [] }

    /// Polls (up to 5 s) until `condition` holds.
    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<250 where !condition() { try? await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }

    func testDoneCommitsOneAdjustStepAndReturnsToNeutral() async throws {
        let (model, _) = try await adjustModel("Done")
        let before = model.snapshot.rgba, revision = model.snapshot.version.revision, count = history(model).count
        model.setAdjust(.exposure, to: 1, final: true)
        model.setAdjust(.contrast, to: 20, final: true)
        model.setAdjustLook(.warm)
        XCTAssertTrue(model.adjust.isPending)
        let shown = await eventually { model.stagedImage != nil }
        XCTAssertTrue(shown, "The pending values show through the staged preview")
        XCTAssertEqual(model.snapshot.version.revision, revision, "Pending values touch nothing")
        let ok = await model.commitAdjust()
        XCTAssertTrue(ok); XCTAssertNil(model.error)
        XCTAssertEqual(history(model).last, "Adjust"); XCTAssertEqual(history(model).count, count + 1)
        XCTAssertEqual(model.snapshot.version.revision, revision + 1)
        XCTAssertFalse(model.adjust.isPending); XCTAssertNil(model.stagedImage)
        XCTAssertNotEqual(model.snapshot.rgba, before)
        await model.apply(.undo)
        XCTAssertEqual(model.snapshot.rgba, before, "One Undo removes the whole adjustment")
        XCTAssertEqual(history(model).count, count)
        // Nothing pending: Done is a success that does nothing.
        let nothing = await model.commitAdjust()
        XCTAssertTrue(nothing); XCTAssertEqual(history(model).count, count)
    }

    func testCommitTwiceRunsOnce() async throws {
        let (model, _) = try await adjustModel("Twice")
        let revision = model.snapshot.version.revision
        model.setAdjust(.saturation, to: -40, final: true)
        // Each caller sees the step landed as soon as it returns: the one that did not commit waited for the other.
        func done() async -> (Bool, String?) { let ok = await model.commitAdjust(); return (ok, model.snapshot.document?.history.last) }
        async let first = done()
        async let second = done()
        let (a, b) = await (first, second)
        XCTAssertTrue(a.0); XCTAssertTrue(b.0)
        XCTAssertEqual(a.1, "Adjust"); XCTAssertEqual(b.1, "Adjust")
        XCTAssertEqual(model.snapshot.version.revision, revision + 1)
        XCTAssertEqual(history(model).filter { $0 == "Adjust" }.count, 1)
    }

    /// A command started while the commit is in flight waits for it, then runs on top (it is not dropped as busy).
    func testEditDuringCommitWaitsForIt() async throws {
        let (model, _) = try await adjustModel("Queue")
        let count = history(model).count
        model.setAdjust(.exposure, to: -1, final: true)
        async let done = model.commitAdjust()
        async let fill: Void = model.run("edit.fill", ["color": .string("#00ff00")])
        let (ok, _) = await (done, fill)
        XCTAssertTrue(ok); XCTAssertNil(model.error)
        XCTAssertEqual(Array(history(model).dropFirst(count)), ["Adjust", "Fill"])
    }

    /// A commit started but not landed yet: Undo waits for it and then undoes it (never the step under it).
    func testUndoRightAfterDoneUndoesTheAdjustment() async throws {
        let (model, _) = try await adjustModel("UndoRace")
        let before = history(model), rgba = model.snapshot.rgba
        model.setAdjust(.exposure, to: 1, final: true)
        let done = Task { await model.commitAdjust() }
        while model.adjustCommit == nil { await Task.yield() }
        await model.apply(.undo)
        let ok = await done.value
        XCTAssertTrue(ok); XCTAssertNil(model.error)
        XCTAssertEqual(history(model), before, "The fill under the adjustment is intact")
        XCTAssertEqual(model.snapshot.rgba, rgba)
        XCTAssertTrue(model.snapshot.canRedo, "The adjustment is the redo step")
    }

    /// Still busy past the wait (an Ask Senko message holding the image): the commit says so and keeps the values, and
    /// the action waiting on it reports instead of vanishing.
    func testBusyPastTheWaitKeepsValuesAndSaysSo() async throws {
        let (model, _) = try await adjustModel("Held")
        model.idleWaitBound = .milliseconds(100)
        model.setAdjust(.contrast, to: 40, final: true)
        let values = model.adjust.values, version = model.snapshot.version
        model.busy = true
        let ok = await model.commitAdjust()
        XCTAssertFalse(ok)
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.adjust.values, values)
        XCTAssertEqual(model.snapshot.version, version)
        model.error = nil
        let closed = await model.close()
        XCTAssertFalse(closed); XCTAssertNotNil(model.error, "Close says why it did not close")
        model.busy = false
        let retried = await model.commitAdjust()
        XCTAssertTrue(retried); XCTAssertEqual(history(model).last, "Adjust")
    }

    func testDoneRacingAToolSwitchCommitsOnce() async throws {
        let (model, _) = try await adjustModel("Race")
        model.openTool(.adjustments)
        let revision = model.snapshot.version.revision
        model.setAdjust(.vibrance, to: 30, final: true)
        async let done = model.commitAdjust()
        model.openTool(.move)
        let ok = await done
        XCTAssertTrue(ok)
        _ = await eventually { model.snapshot.version.revision > revision && !model.busy }
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.snapshot.version.revision, revision + 1)
        XCTAssertEqual(history(model).filter { $0 == "Adjust" }.count, 1)
    }

    func testLeaveWhileSavingStillCommits() async throws {
        let (model, _) = try await adjustModel("Saving")
        model.openTool(.adjustments)
        model.setAdjust(.brightness, to: 40, final: true)
        let saving = Task { await model.save() }
        model.openTool(.layers)
        await saving.value
        let landed = await eventually { history(model).last == "Adjust" && !model.busy }
        XCTAssertTrue(landed, "\(history(model))")
        XCTAssertFalse(model.adjust.isPending)
        XCTAssertEqual(history(model).filter { $0 == "Adjust" }.count, 1)
    }

    func testFailedCommitRestoresValues() async throws {
        let (model, coordinator) = try await adjustModel("Fail")
        model.setAdjust(.exposure, to: 1, final: true)
        model.setAdjustLook(.mono)
        let pendingValues = model.adjust.values
        // The model is not observing: a fill behind its back leaves its revision stale.
        _ = try await coordinator.run(.init(id: "edit.fill", params: ["color": .string("#ffffff")]), expected: model.snapshot.version)
        let ok = await model.commitAdjust()
        XCTAssertFalse(ok)
        XCTAssertNotNil(model.error)
        XCTAssertTrue(model.adjust.isPending); XCTAssertEqual(model.adjust.values, pendingValues)
        XCTAssertFalse(history(model).contains("Adjust"))
        // A command behind a failed commit does not run (it would land the values on another layer's state).
        let revision = model.snapshot.version.revision
        _ = try await coordinator.run(.init(id: "edit.fill", params: ["color": .string("#000000")]), expected: model.snapshot.version)
        await model.run("image.adjustments.invert")
        XCTAssertEqual(model.snapshot.document?.history.last, "Fill")
        XCTAssertTrue(model.adjust.isPending)
        XCTAssertNotEqual(model.snapshot.version.revision, revision)
        // Fresh again: Done now lands.
        let retried = await model.commitAdjust()
        XCTAssertTrue(retried); XCTAssertEqual(history(model).last, "Adjust")
    }

    func testLeavingAdjustCommits() async throws {
        let cases: [(String, (ImagesEditorModel) async -> Void)] = [
            ("move", { $0.openTool(.move) }),
            ("closeTool", { $0.openTool(nil) }),
            ("layerSelect", { model in
                let other = model.snapshot.document?.flattenedLayers.first { $0.id != model.snapshot.document?.activeLayer }?.id ?? 0
                await model.run("layer.select", ["layer": .number(Double(other))])
            }),
            ("close", { _ = await $0.close() }),
            ("ask", { await $0.prepareForAsk() }),
        ]
        for (name, leave) in cases {
            let (model, _) = try await adjustModel("Leave \(name)", twoLayers: true)
            model.openTool(.adjustments)
            let count = history(model).count
            model.setAdjust(.exposure, to: 0.5, final: true)
            await leave(model)
            let landed = await eventually { history(model).count == count + 1 && !model.busy }
            XCTAssertTrue(landed, name)
            XCTAssertEqual(history(model).last, "Adjust", name)
            XCTAssertFalse(model.adjust.isPending, name)
            XCTAssertNil(model.error, name)
        }
    }

    /// Text opened while Adjust's values are pending, or while their commit (Done) is still in flight: once the commit
    /// lands, Text's version is the landed snapshot's, so its Apply is not stale from the start.
    func testTextOpenedLeavingAdjustIsCurrentOnceTheCommitLands() async throws {
        for inFlight in [false, true] {
            let name = inFlight ? "in flight" : "pending"
            let (model, _) = try await adjustModel("Text \(name)")
            model.openTool(.adjustments)
            let revision = model.snapshot.version.revision
            model.setAdjust(.exposure, to: 0.5, final: true)
            var done: Task<Bool, Never>?
            if inFlight {
                done = Task { await model.commitAdjust() }
                while model.adjustCommit == nil { await Task.yield() }
                XCTAssertFalse(model.adjust.isPending, name)
            }
            model.openTool(.text)
            if let done { _ = await done.value }
            let landed = await eventually { model.snapshot.version.revision == revision + 1 && !model.busy && model.adjustCommit == nil }
            XCTAssertTrue(landed, name)
            let current = await eventually { model.toolVersion == model.snapshot.version }
            XCTAssertTrue(current, "Text opens on the landed adjustment (\(name))")
            XCTAssertEqual(history(model).filter { $0 == "Adjust" }.count, 1, name)
        }
    }

    /// Every other commit site: Add image, Share/export, a stroke (or any canvas edit), any non-undo command.
    func testOtherEditsCommitFirst() async throws {
        let cases: [(String, String?, (ImagesEditorModel) async -> Void)] = [
            ("addImage", nil, { model in
                await model.addImage(try! ImagesImportedImage.decode(ScriptedSlidesImageGenerator.png(width: 20, height: 10), name: "Add.png"))
            }),
            ("export", nil, { model in
                let ok = await model.prepareForExport()
                XCTAssertTrue(ok)
            }),
            ("stroke", "Brush Tool", { model in
                await model.stroke([CGPoint(x: 4, y: 4), CGPoint(x: 30, y: 30)], expected: model.snapshot.version)
            }),
            ("invert", nil, { await $0.apply(.invert) }),
            ("fill", "Fill", { await $0.run("edit.fill", ["color": .string("#00ff00")]) }),
        ]
        for (name, label, edit) in cases {
            let (model, _) = try await adjustModel("Other \(name)")
            model.openTool(.adjustments)
            let count = history(model).count
            model.setAdjust(.contrast, to: 30, final: true)
            await edit(model)
            XCTAssertNil(model.error, name)
            XCTAssertFalse(model.adjust.isPending, name)
            let steps = Array(history(model).dropFirst(count))
            XCTAssertEqual(steps.first, "Adjust", "\(name): \(steps)")
            if let label { XCTAssertEqual(steps.dropFirst().first, label, name) }
            if name != "export" { XCTAssertEqual(steps.count, 2, "\(name): \(steps)") } else { XCTAssertEqual(steps.count, 1) }
        }
    }

    func testSelectingAnotherLayerCommitsFirstAndClearsThePreview() async throws {
        let (model, _) = try await adjustModel("Select", twoLayers: true)
        model.openTool(.adjustments)
        let document = try XCTUnwrap(model.snapshot.document)
        let top = try XCTUnwrap(document.activeLayer)
        let bottom = try XCTUnwrap(document.flattenedLayers.first { $0.id != top }?.id)
        let count = history(model).count
        model.setAdjust(.exposure, to: 1, final: true)
        let shown = await eventually { model.stagedImage != nil }
        XCTAssertTrue(shown)
        await model.run("layer.select", ["layer": .number(Double(bottom))])
        XCTAssertEqual(model.snapshot.document?.activeLayer, bottom)
        XCTAssertEqual(Array(history(model).dropFirst(count)).first, "Adjust")
        XCTAssertFalse(model.adjust.isPending)
        // A render for the old layer still in flight never comes back over the new state.
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(model.stagedImage)
        // Values set now belong to the new layer and stage from its state.
        model.setAdjust(.saturation, to: 20, final: true)
        XCTAssertEqual(model.adjustLayer, bottom)
    }

    func testOutsideRevisionCommitsOnTop() async throws {
        let (model, coordinator) = try await adjustModel("Outside")
        model.setAdjust(.exposure, to: 1, final: true)
        let live = model.snapshot
        let agent = try await coordinator.agentEdit(live.version.project, revision: live.version.revision,
            commands: [.init(id: "edit.fill", params: ["color": .string("#336699")])], version: try await coordinator.agentVersion(live.version.project))
        model.receive(agent)
        let landed = await eventually { history(model).last == "Adjust" && !model.busy }
        XCTAssertTrue(landed, "\(history(model))")
        XCTAssertEqual(model.snapshot.version.revision, agent.version.revision + 1)
        XCTAssertFalse(model.adjust.isPending)
        XCTAssertEqual(history(model).suffix(2).first, history(agent.document!).last, "The agent's step stays under the adjustment")
    }
    private func history(_ document: ImagesDocument) -> [String] { document.history }

    func testOutsideRevisionDropsPendingWhenLayerGone() async throws {
        let (model, coordinator) = try await adjustModel("Gone", twoLayers: true)
        let layer = try XCTUnwrap(model.snapshot.document?.activeLayer)
        model.setAdjust(.exposure, to: 1, final: true)
        let live = model.snapshot
        let agent = try await coordinator.agentEdit(live.version.project, revision: live.version.revision,
            commands: [.init(id: "layer.delete", params: [:])], version: try await coordinator.agentVersion(live.version.project))
        XCTAssertFalse(agent.document?.flattenedLayers.contains { $0.id == layer } ?? true)
        model.receive(agent)
        XCTAssertFalse(model.adjust.isPending, "Pending values belong to the deleted layer")
        XCTAssertNil(model.stagedImage)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(model.snapshot.version, agent.version)
        XCTAssertFalse(history(model).contains("Adjust"))
    }

    func testUndoWithPendingLeavesHistoryAlone() async throws {
        let (model, _) = try await adjustModel("Undo")
        await model.apply(.undo); await model.apply(.redo)   // a redo step exists after the undo below
        await model.apply(.undo)
        XCTAssertTrue(model.snapshot.canRedo)
        let version = model.snapshot.version, canUndo = model.snapshot.canUndo
        model.setAdjust(.vibrance, to: 50, final: true)
        XCTAssertFalse(model.canRedoNow, "Redo waits while values are pending")
        XCTAssertTrue(model.canUndoNow)
        _ = await eventually { model.stagedImage != nil }
        // Redo and a History jump do nothing while pending.
        await model.apply(.redo)
        XCTAssertEqual(model.snapshot.version, version)
        await model.jumpHistory(to: history(model).count)
        XCTAssertEqual(model.snapshot.version, version)
        XCTAssertTrue(model.adjust.isPending)
        // Undo is Reset.
        await model.apply(.undo)
        XCTAssertEqual(model.snapshot.version, version); XCTAssertEqual(model.snapshot.canUndo, canUndo)
        XCTAssertFalse(model.adjust.isPending); XCTAssertEqual(model.adjust.values, ImagesAdjustValues())
        XCTAssertNil(model.stagedImage)
        XCTAssertTrue(model.canRedoNow)
    }

    func testAutosaveDoesNotCommitPending() async throws {
        let (model, _) = try await adjustModel("Autosave")
        model.setAdjust(.exposure, to: 1, final: true)
        await model.save()
        XCTAssertTrue(model.snapshot.isSaved, "The committed state saved")
        XCTAssertFalse(history(model).contains("Adjust"))
        XCTAssertTrue(model.adjust.isPending)
    }

    /// Folding the Duo backgrounds the app: nothing commits, the values stay pending (ruling 2).
    func testBackgroundKeepsPendingValues() async throws {
        let (model, _) = try await adjustModel("Background")
        model.openTool(.adjustments)
        model.setActiveAdjust(.contrast)
        model.setAdjust(.contrast, to: 25, final: true)
        let values = model.adjust.values
        await model.enteredBackground()
        XCTAssertFalse(history(model).contains("Adjust"))
        XCTAssertTrue(model.snapshot.isSaved)
        XCTAssertEqual(model.adjust.values, values); XCTAssertEqual(model.adjust.active, .contrast)
    }

    func testLayoutChangeKeepsPendingValues() async throws {
        let (model, _) = try await adjustModel("Layout")
        model.openTool(.adjustments)
        model.setActiveAdjust(.saturation)
        model.setAdjust(.saturation, to: 35, final: true)
        model.setAdjustLook(.cool)
        let values = model.adjust.values, revision = model.snapshot.version.revision
        for mode in [ImagesLayoutMode.wide, .tabletop, .compact] {
            model.layoutMode = mode
            XCTAssertEqual(model.adjust.values, values); XCTAssertEqual(model.adjust.active, .saturation)
            XCTAssertEqual(model.snapshot.version.revision, revision)
        }
    }

    func testPreviewFollowsValuesAndNeutralCancels() async throws {
        let (model, _) = try await adjustModel("Preview")
        model.setAdjust(.sharpen, to: 80, final: true)
        let shown = await eventually { model.stagedImage != nil }
        XCTAssertTrue(shown)
        model.setAdjust(.sharpen, to: 0, final: true)
        XCTAssertFalse(model.adjust.isPending); XCTAssertNil(model.stagedImage)
        model.setAdjustLook(.mono)
        let again = await eventually { model.stagedImage != nil }
        XCTAssertTrue(again)
        model.resetAdjust()
        XCTAssertFalse(model.adjust.isPending); XCTAssertNil(model.stagedImage)
    }

    func testBlockedLayerIgnoresSetters() async throws {
        let (model, _) = try await adjustModel("Blocked")
        await model.run("type.create", ["text": .string("Hi"), "size": .number(16), "x": .number(4), "y": .number(40)])
        XCTAssertEqual(model.snapshot.document?.active?.kind, "Type")
        XCTAssertFalse(model.adjustEligible); XCTAssertEqual(model.adjustBlocked, .notPixels)
        model.setAdjust(.exposure, to: 1, final: true); model.setAdjustLook(.warm); model.setActiveAdjust(.sharpen)
        XCTAssertFalse(model.adjust.isPending); XCTAssertEqual(model.adjust.active, .exposure)
        XCTAssertNil(model.stagedImage)
    }

    func testCoordinatorLayerPreviewIsARead() async throws {
        let (model, coordinator) = try await adjustModel("Tile")
        let layer = try XCTUnwrap(model.snapshot.document?.activeLayer)
        let version = model.snapshot.version
        let plain = try await coordinator.layerThumbnail(layer, size: 32, expected: version)
        let mono = try await coordinator.layerPreview(layer, size: 32, steps: ImagesAdjustRules.lookSteps(.mono), expected: version)
        XCTAssertEqual(mono.width, plain.width); XCTAssertEqual(mono.height, plain.height)
        XCTAssertNotEqual(mono.rgba, plain.rgba)
        let now = try await coordinator.current(version.project)
        XCTAssertEqual(now.version, version)
        _ = try await coordinator.run(.init(id: "edit.fill", params: ["color": .string("#ffffff")]), expected: version)
        do {
            _ = try await coordinator.layerPreview(layer, size: 32, steps: [], expected: version)
            XCTFail("A moved revision is stale")
        } catch { XCTAssertEqual(error as? ImagesFailure, .stale) }
    }

    // MARK: Task 6: panel rules and look tiles

    /// A tile image `width` pixels wide: the test's render tags each tile with its layer this way.
    private static func image(width: Int) -> CGImage {
        let context = CGContext(data: nil, width: width, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    /// Counts reads (layer, look, revision); each tile is as wide as its layer id.
    private final class TileReads {
        var reads: [(UInt64, ImagesAdjustLook, UInt64)] = []
    }
    private func countingTiles() -> (ImagesAdjustTiles, TileReads) {
        let reads = TileReads()
        let tiles = ImagesAdjustTiles { layer, look, revision in
            reads.reads.append((layer, look, revision))
            try await Task.sleep(for: .milliseconds(5))
            return Self.image(width: Int(layer))
        }
        return (tiles, reads)
    }
    private func settle(_ tiles: ImagesAdjustTiles) async {
        for _ in 0..<400 where !tiles.isIdle { try? await Task.sleep(for: .milliseconds(5)) }
        for _ in 0..<10 { await Task.yield() }
    }

    /// Review Focus 2: a tile is only ever the layer it was asked for; a read in flight for the old layer never lands
    /// as the new one's.
    func testTilesNeverShowAnotherLayer() async {
        let (tiles, _) = countingTiles()
        tiles.request(layer: 1, revision: 1, blocked: false)
        await settle(tiles)
        XCTAssertEqual(tiles.tile(.warm, layer: 1)?.width, 1)
        XCTAssertNil(tiles.tile(.warm, layer: 2))
        XCTAssertNil(tiles.tile(.none, layer: 1), "None shows the plain thumbnail, not a tile")
        // Another layer while layer 1's reads run: nothing of layer 1 is shown as layer 2.
        tiles.request(layer: 3, revision: 2, blocked: false)
        tiles.request(layer: 2, revision: 2, blocked: false)
        XCTAssertNil(tiles.tile(.warm, layer: 2)); XCTAssertNil(tiles.tile(.warm, layer: 1))
        await settle(tiles)
        for look in [ImagesAdjustLook.warm, .cool, .mono] { XCTAssertEqual(tiles.tile(look, layer: 2)?.width, 2, "\(look)") }
        XCTAssertNil(tiles.tile(.warm, layer: 1)); XCTAssertNil(tiles.tile(.warm, layer: 3))
        tiles.reset()
        XCTAssertNil(tiles.tile(.warm, layer: 2), "Another canvas: nothing cached applies")
    }

    /// Review Focus 3: no read while a canvas gesture or a dial drag is on; the remembered request catches up after it.
    func testNoTileReadWhileBlockedThenCatchUp() async {
        let (tiles, reads) = countingTiles()
        tiles.request(layer: 1, revision: 1, blocked: true)
        await settle(tiles)
        XCTAssertEqual(reads.reads.count, 0)
        XCTAssertTrue(ImagesAdjustTiles.blocked(gesture: true, dragging: false))
        XCTAssertTrue(ImagesAdjustTiles.blocked(gesture: false, dragging: true))
        XCTAssertFalse(ImagesAdjustTiles.blocked(gesture: false, dragging: false))
        tiles.request(layer: 1, revision: 1, blocked: false)
        await settle(tiles)
        XCTAssertEqual(reads.reads.map(\.1), [.warm, .cool, .mono], "The three looks, in order")
        // A gesture starting mid-run: the read in flight finishes, no other starts until it ends.
        tiles.request(layer: 1, revision: 2, blocked: false)
        tiles.request(layer: 1, revision: 2, blocked: true)
        await settle(tiles)
        XCTAssertLessThanOrEqual(reads.reads.count, 4)
        tiles.request(layer: 1, revision: 2, blocked: false)
        await settle(tiles)
        XCTAssertEqual(reads.reads.filter { $0.2 == 2 }.count, 3)
    }

    /// Tiles show the look on the committed layer: the same (layer, revision) is not read again; a new revision is.
    func testTilesRefreshOnNewRevisionOnly() async {
        let (tiles, reads) = countingTiles()
        tiles.request(layer: 1, revision: 4, blocked: false)
        await settle(tiles)
        tiles.request(layer: 1, revision: 4, blocked: false)
        await settle(tiles)
        XCTAssertEqual(reads.reads.count, 3, "The same key reads once")
        tiles.request(layer: 1, revision: 5, blocked: false)
        XCTAssertEqual(tiles.tile(.cool, layer: 1)?.width, 1, "The last tile stays up while the new revision reads")
        await settle(tiles)
        XCTAssertEqual(reads.reads.count, 6, "A new revision reads the three looks again")
        XCTAssertEqual(reads.reads.suffix(3).map(\.2), [5, 5, 5])
    }

    /// Ruling 1: a sign except at zero; Exposure one decimal; the others whole; Sharpen (one-sided) unsigned.
    func testValueText() {
        let en = Locale(identifier: "en_US")
        let cases: [(ImagesAdjustDial, Double, String)] = [(.exposure, 0.5, "+0.5"), (.exposure, 0.4, "+0.4"),
            (.exposure, -1.25, "\u{2212}1.3"), (.exposure, 0, "0"), (.contrast, 20, "+20"), (.saturation, -10, "\u{2212}10"),
            (.sharpen, 40, "40"), (.vibrance, 0, "0"), (.brightness, 150, "+150")]
        for (dial, value, text) in cases {
            XCTAssertEqual(ImagesAdjustPanel.valueText(dial, value, locale: en), text, "\(dial) \(value)")
        }
    }

    /// Ruling 6: values reset from outside (a commit took them) while a dial drag is live end the drag; it never
    /// applies the finger's position again on top of the committed adjustment.
    func testDragEndsWhenValuesChangeFromOutside() async throws {
        let (model, _) = try await adjustModel("Drag")
        model.openTool(.adjustments)
        var drag = ImagesAdjustDrag(dial: .exposure, values: model.adjust.values)
        XCTAssertTrue(drag.move(to: 0.5, in: model))
        XCTAssertTrue(drag.move(to: 0.8, in: model))
        XCTAssertEqual(model.adjust.values[.exposure], 0.8, accuracy: 1e-9)
        let revision = model.snapshot.version.revision
        // An outside exit commits the values mid-drag.
        await model.commitAdjust()
        XCTAssertEqual(model.snapshot.version.revision, revision + 1)
        XCTAssertFalse(drag.move(to: 0.9, in: model), "The drag is over")
        XCTAssertFalse(drag.release(in: model))
        XCTAssertFalse(model.adjust.isPending, "No second adjustment stacked")
        XCTAssertTrue(drag.ended)
        // A drag that is not interrupted lands its last value on release.
        var next = ImagesAdjustDrag(dial: .contrast, values: model.adjust.values)
        XCTAssertTrue(next.move(to: 30, in: model))
        XCTAssertTrue(next.release(in: model))
        XCTAssertEqual(model.adjust.values[.contrast], 30)
    }

    /// Fix round 1: a phone never stacks the looks row on the dials (it has a Looks page); a tabletop's flat half shows
    /// it above the dials while both fit, else behind the header's Looks toggle.
    func testPhoneLooksCollapseRule() {
        let regular: CGFloat = 13.4, largest: CGFloat = 41
        XCTAssertFalse(ImagesAdjustPanel.phoneLooksInline(tabletop: false, available: .infinity, labelLine: regular),
                       "A phone shows Dials or Looks, never both")
        XCTAssertTrue(ImagesAdjustPanel.phoneLooksInline(tabletop: true, available: 246, labelLine: regular))
        XCTAssertFalse(ImagesAdjustPanel.phoneLooksInline(tabletop: true, available: 246, labelLine: largest))
        XCTAssertFalse(ImagesAdjustPanel.phoneLooksInline(tabletop: true, available: 120, labelLine: regular), "A short flat half")
    }

    /// Finding 3: a dial drag has a hold of its own. Its end never releases a canvas gesture's hold, and while it is on
    /// the look tiles read nothing; they catch up when it ends.
    func testDialDragHoldIsItsOwnAndHoldsTheTiles() async throws {
        let (model, _) = try await adjustModel("Dial hold")
        let layer = try XCTUnwrap(model.snapshot.document?.activeLayer)
        let tick = model.gestureTick
        model.gestureBegan()
        model.adjustDragBegan()
        XCTAssertTrue(model.adjustTilesBlocked)
        model.adjustDragEnded()
        XCTAssertFalse(model.adjustDragActive)
        XCTAssertTrue(model.gestureActive, "Ending a dial drag never releases a canvas gesture")
        XCTAssertTrue(model.adjustTilesBlocked, "The canvas gesture still holds the tiles")
        model.gestureEnded()
        XCTAssertFalse(model.adjustTilesBlocked)
        XCTAssertEqual(model.gestureTick, tick + 4, "Each hold's start and end ticks once")
        model.adjustDragEnded()
        XCTAssertEqual(model.gestureTick, tick + 4, "An end with no drag is not a tick")
        // A dial drag alone: the request waits, nothing is read.
        model.adjustDragBegan()
        model.requestAdjustTiles()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(model.adjustTiles.isIdle)
        XCTAssertNil(model.adjustTiles.tile(.warm, layer: layer), "No read during a dial drag")
        model.adjustDragEnded()
        model.requestAdjustTiles()
        let done = await eventually { model.adjustTiles.tile(.mono, layer: layer) != nil && model.adjustTiles.isIdle }
        XCTAssertTrue(done, "The tiles catch up after the drag")
    }

    /// Ruling 2: a canvas gesture's start and end are observable, so tiles can stop and ask again.
    func testGestureTickIsObservable() async throws {
        let (model, _) = try await adjustModel("Tick")
        let start = model.gestureTick
        final class Flag: @unchecked Sendable { var on = false }
        let changed = Flag()
        withObservationTracking { _ = model.gestureTick } onChange: { changed.on = true }
        model.gestureBegan()
        XCTAssertTrue(changed.on); XCTAssertTrue(model.gestureActive)
        model.gestureEnded()
        XCTAssertEqual(model.gestureTick, start + 2); XCTAssertFalse(model.gestureActive)
        model.gestureEnded()
        XCTAssertEqual(model.gestureTick, start + 2, "An end with no gesture is not a tick")
    }

    /// The model's tiles read the look on the committed layer through the coordinator (192 px) and drop on another canvas.
    func testModelTilesReadTheCommittedLayer() async throws {
        let (model, _) = try await adjustModel("Tiles")
        let layer = try XCTUnwrap(model.snapshot.document?.activeLayer)
        XCTAssertEqual(ImagesAdjustTiles.pixelSize, 192)
        model.setAdjust(.exposure, to: 2, final: true)
        model.adjustTiles.request(layer: layer, revision: model.snapshot.version.revision, blocked: false)
        let done = await eventually { model.adjustTiles.tile(.mono, layer: layer) != nil && model.adjustTiles.isIdle }
        XCTAssertTrue(done)
        XCTAssertTrue(model.adjust.isPending, "Reading tiles commits nothing")
        XCTAssertNotNil(model.adjustTiles.tile(.warm, layer: layer))
    }
}
