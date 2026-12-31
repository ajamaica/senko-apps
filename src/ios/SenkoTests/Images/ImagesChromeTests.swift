import XCTest
import SwiftUI
@testable import Senko

/// The Photos editor's chrome registry: the tool rail mirrors src/shared/images/ui/tools.json
/// (Android twin reads the same file) and every tool/command glyph is distinct.
final class ImagesChromeTests: XCTestCase {
    func testToolRegistryMatchesSharedJSON() throws {
        let rows = try SlidesSharedCases.json("shared/images/ui/tools.json")["tools"].array
        let expected = rows.map { [$0["id"].text, $0["label"].text, $0["ios"].text, String($0["wideOnly"].flag), String($0["phoneOnly"].flag)] }
        let actual = ImagesTool.supported.map { [$0.id.rawValue, $0.title, $0.symbol, String($0.wideOnly), String($0.phoneOnly)] }
        XCTAssertFalse(expected.isEmpty)
        XCTAssertEqual(actual, expected)
        XCTAssertEqual(Array(actual.map { $0[0] }.prefix(5)), ["move", "selection", "crop", "paint", "erase"])
        XCTAssertFalse(actual.contains { $0[0] == "transform" }, "Move replaces Transform")
    }

    /// Erase is its own tool only on wide layouts; a phone keeps Brush's Paint/Erase switch. Layers is a tool only on
    /// the phone: the wide layout's Layers panel is always open under Properties | History.
    func testWideOnlyToolsHiddenOnCompact() {
        let compact = ImagesTool.visible(compact: true).map(\.id)
        let wide = ImagesTool.visible(compact: false).map(\.id)
        XCTAssertFalse(compact.contains(.erase))
        XCTAssertTrue(wide.contains(.erase))
        XCTAssertTrue(compact.contains(.layers))
        XCTAssertFalse(wide.contains(.layers))
        XCTAssertEqual(wide, ImagesTool.supported.filter { !$0.phoneOnly }.map(\.id))
        XCTAssertEqual(compact, ImagesTool.supported.filter { !$0.wideOnly }.map(\.id))
    }

    /// The editor's arrangement is a pure function of its area, text size and crease, pinned by the case file Android
    /// reads too (src/shared/images/ui/layout-cases.json).
    func testLayoutCasesMatchSharedJSON() throws {
        let cases = try SlidesSharedCases.json("shared/images/ui/layout-cases.json")["cases"].array
        XCTAssertGreaterThanOrEqual(cases.count, 12)
        for item in cases {
            let crease: CGFloat? = item["posture"].text == "tabletop" && item["crease"].number > 0
                ? CGFloat(item["crease"].number) : nil
            let mode = ImagesLayout.mode(width: item["width"].number, height: item["height"].number,
                                         accessibility: item["accessibility"].flag, crease: crease)
            XCTAssertEqual(mode.rawValue, item["expect"].text, item["name"].text)
        }
        XCTAssertEqual(Set(cases.map { $0["expect"].text }), ["compact", "wide", "tabletop"])
    }

    /// The editor's crease comes from the hinge and where the editor sits in its window: half-open with the Duo's inner
    /// display in landscape gives the midline, local to the area (so tabletop); flat, folded or portrait gives none.
    func testTabletopCreaseFromThePosture() {
        let window = CGSize(width: 951, height: 669), area = CGRect(x: 0, y: 100, width: 951, height: 569)
        let crease = ImagesLayout.crease(posture: .partiallyOpen, windowSize: window, frameInWindow: area)
        XCTAssertEqual(crease, 234.5)
        XCTAssertEqual(ImagesLayout.mode(width: 951, height: 569, accessibility: false, crease: crease), .tabletop)
        XCTAssertEqual(ImagesLayout.mode(width: 951, height: 569, accessibility: true, crease: crease), .tabletop)
        for posture in [HingePosture.unavailable, .closed, .fullyOpen] {
            XCTAssertNil(ImagesLayout.crease(posture: posture, windowSize: window, frameInWindow: area), "\(posture)")
        }
        XCTAssertEqual(ImagesLayout.mode(width: 951, height: 569, accessibility: false,
                                         crease: ImagesLayout.crease(posture: .fullyOpen, windowSize: window, frameInWindow: area)), .wide)
        // The inner display in portrait: the fold runs down the middle, not across; no tabletop.
        XCTAssertNil(ImagesLayout.crease(posture: .partiallyOpen, windowSize: CGSize(width: 669, height: 951),
                                         frameInWindow: CGRect(x: 0, y: 100, width: 669, height: 851)))
    }

    private func temporaryStore() throws -> ImagesStore {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return ImagesStore(root: root)
    }

    /// Folding, unfolding or turning the device mid-edit: the arrangement is recomputed from the size alone, so the
    /// tool, zoom, pan and Move's open transform all stay and nothing commits (no new history step, no new revision).
    @MainActor
    func testLayoutSwitchKeepsToolZoomAndPending() async throws {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title: "Layout", width: 64, height: 64, owner: owner)
        let model = ImagesEditorModel(snapshot: initial, owner: owner, coordinator: coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for: .seconds(3600)) }
        addTeardownBlock { try? await coordinator.close(initial.version.project, owner: owner) }
        await model.run("layer.new.layer")
        await model.run("select.rect", ["x": .number(4), "y": .number(4), "width": .number(16), "height": .number(16)])
        await model.run("edit.fill", ["color": .string("#ff0000")])
        await model.run("select.deselect")
        XCTAssertNil(model.error)
        model.openTool(.move)
        let target = try XCTUnwrap(model.transformTarget)
        await model.finishMove(target, to: CGRect(x: target.rect.minX, y: target.rect.minY, width: target.rect.width * 2,
                                                  height: target.rect.height * 2), angle: 0)
        let pending = try XCTUnwrap(model.pending)
        model.zoom = 2; model.pan = CGSize(width: 12, height: -8)
        let revision = model.snapshot.version.revision, steps = model.snapshot.document?.history.count
        let sizes: [(CGFloat, CGFloat, CGFloat?)] = [(402, 790, nil), (834, 1130, nil), (951, 569, 234.5), (1194, 770, nil),
                                                    (951, 569, 234.5), (402, 790, nil)]
        let modes = sizes.map { ImagesLayout.mode(width: $0.0, height: $0.1, accessibility: false, crease: $0.2) }
        XCTAssertEqual(modes, [.compact, .wide, .tabletop, .wide, .tabletop, .compact])
        for mode in modes { model.layoutMode = mode }
        XCTAssertEqual(model.selectedTool, .move)
        XCTAssertEqual(model.zoom, 2)
        XCTAssertEqual(model.pan, CGSize(width: 12, height: -8))
        XCTAssertEqual(model.pending?.rect, pending.rect)
        XCTAssertEqual(model.snapshot.version.revision, revision)
        XCTAssertEqual(model.snapshot.document?.history.count, steps)
        XCTAssertFalse(model.busy)
    }

    /// A layout switch mid-rename: the panel that goes away lets the rename go, the other layout's panel takes it with
    /// what was typed, and nothing commits. Let go with nobody taking it (a tap elsewhere, the panel closed), it commits
    /// as one step; Esc commits nothing.
    @MainActor
    func testLayerRenameMovesBetweenPanelsWithoutCommitting() async throws {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title: "Rename", width: 16, height: 16, owner: owner)
        let model = ImagesEditorModel(snapshot: initial, owner: owner, coordinator: coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for: .seconds(3600)) }
        model.layerRenameGrace = .milliseconds(50)
        addTeardownBlock { try? await coordinator.close(initial.version.project, owner: owner) }
        await model.run("layer.new.layer")
        let layer = try XCTUnwrap(model.snapshot.document?.activeLayer)
        let name = try XCTUnwrap(model.snapshot.document?.active?.name)
        let revision = model.snapshot.version.revision, steps = model.snapshot.document?.history.count
        let compactPanel = UUID(), widePanel = UUID()
        model.beginLayerRename(layer, name: name, owner: compactPanel)
        model.positioning = true
        // The switch: the wide panel appears (claims) and the compact one disappears (releases with what was typed), in
        // either order.
        XCTAssertTrue(model.claimLayerRename(widePanel))
        model.releaseLayerRename(compactPanel, draft: "Sky")
        model.layoutMode = .wide
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.layerRename?.draft, "Sky")
        XCTAssertEqual(model.layerRename?.owner, widePanel)
        XCTAssertTrue(model.positioning, "Position & size stays open")
        // And back, the release first this time.
        model.releaseLayerRename(widePanel, draft: "Sky")
        XCTAssertTrue(model.claimLayerRename(compactPanel))
        model.layoutMode = .compact
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.layerRename?.draft, "Sky")
        XCTAssertEqual(model.snapshot.version.revision, revision, "A layout switch commits nothing")
        XCTAssertEqual(model.snapshot.document?.history.count, steps)
        // A tap elsewhere: released, nobody takes it, so it commits once.
        model.releaseLayerRename(compactPanel)
        for _ in 0..<40 where model.snapshot.document?.active?.name != "Sky" { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(model.snapshot.document?.active?.name, "Sky")
        XCTAssertNil(model.layerRename)
        XCTAssertEqual(model.snapshot.document?.history.count, (steps ?? 0) + 1)
        // Esc: nothing.
        model.beginLayerRename(layer, name: "Sky", owner: compactPanel)
        model.layerRename?.draft = "Sea"
        model.cancelLayerRename()
        model.releaseLayerRename(compactPanel)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.snapshot.document?.active?.name, "Sky")
        XCTAssertEqual(model.snapshot.document?.history.count, (steps ?? 0) + 1)
    }

    /// A rename the panel still owns is applied from outside the field with what is typed there (the panel's live text,
    /// not the model's last copy): another tool, a canvas touch or Done each commit it as one step and leave typing mode.
    /// Nothing about the field losing focus reaches the model, so a transient resign commits nothing.
    @MainActor
    func testLayerRenameCommitsFromOutsideWithTheTypedText() async throws {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title: "Rename", width: 16, height: 16, owner: owner)
        let model = ImagesEditorModel(snapshot: initial, owner: owner, coordinator: coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for: .seconds(3600)) }
        addTeardownBlock { try? await coordinator.close(initial.version.project, owner: owner) }
        await model.run("layer.new.layer")
        let layer = try XCTUnwrap(model.snapshot.document?.activeLayer)
        let name = try XCTUnwrap(model.snapshot.document?.active?.name)
        let steps = model.snapshot.document?.history.count ?? 0
        let panel = UUID()
        var typed = name
        model.openTool(.layers)
        model.beginLayerRename(layer, name: name, owner: panel)
        model.layerRenameSource = (panel, { typed })
        model.textEditing = true
        typed = "Skyline"
        // A transient resign: the panel leaves the rename open (the model hears nothing); time passes, nothing commits.
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNotNil(model.layerRename)
        XCTAssertEqual(model.snapshot.document?.history.count, steps, "A blur commits nothing")
        // Another tool applies it, with the live text, as one step.
        model.openTool(.paint)
        for _ in 0..<40 where model.snapshot.document?.active?.name != "Skyline" { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(model.snapshot.document?.active?.name, "Skyline")
        XCTAssertNil(model.layerRename)
        XCTAssertFalse(model.textEditing)
        XCTAssertEqual(model.snapshot.document?.history.count, steps + 1)
        // A source owned by another panel is not read: the model's copy is applied (here, unchanged → no step).
        model.beginLayerRename(layer, name: "Skyline", owner: panel)
        model.layerRenameSource = (UUID(), { "Wrong" })
        model.commitLayerRename()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.snapshot.document?.active?.name, "Skyline")
        XCTAssertEqual(model.snapshot.document?.history.count, steps + 1)
    }

    /// The colour pair under the wide tool column: foreground is the brush colour, background `secondaryColor`;
    /// swap trades them (twice is a no-op) and the brush paints with the new foreground.
    @MainActor
    func testSwapColors() async throws {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title: "Colours", width: 8, height: 8, owner: owner)
        let model = ImagesEditorModel(snapshot: initial, owner: owner, coordinator: coordinator)
        addTeardownBlock { try? await coordinator.close(initial.version.project, owner: owner) }
        model.brushColor = Color(.sRGB, red: 1, green: 0, blue: 0, opacity: 1)
        model.secondaryColor = Color(.sRGB, red: 0, green: 0, blue: 1, opacity: 1)
        XCTAssertEqual(model.colorHex.lowercased(), "#ff0000")
        let revision = model.snapshot.version.revision
        model.swapColors()
        XCTAssertEqual(model.colorHex.lowercased(), "#0000ff")
        XCTAssertEqual(ImagesEditorModel.hex(model.secondaryColor).lowercased(), "#ff0000")
        model.swapColors()
        XCTAssertEqual(model.colorHex.lowercased(), "#ff0000")
        XCTAssertEqual(ImagesEditorModel.hex(model.secondaryColor).lowercased(), "#0000ff")
        XCTAssertEqual(model.snapshot.version.revision, revision, "Swapping colours edits nothing")
        XCTAssertEqual(ImagesEditorModel.hex(ImagesEditorModel.defaultSecondaryColor).lowercased(), "#ffffff")
    }

    /// The canvas toolbar's Zoom ▾: in/out step ×1.5 within 0.25…16, Fit is 1, and a percent preset is the real scale
    /// (one image pixel per point at 100%), so it divides by the fit scale.
    func testZoomMenuStepsAndClamp() {
        typealias T = ImagesCanvasTools
        XCTAssertEqual(T.zoom(after: .zoomIn, from: 1), 1.5, accuracy: 1e-9)
        XCTAssertEqual(T.zoom(after: .zoomOut, from: 1), 1 / 1.5, accuracy: 1e-9)
        XCTAssertEqual(T.zoom(after: .zoomIn, from: 12), 16)
        XCTAssertEqual(T.zoom(after: .zoomIn, from: 16), 16)
        XCTAssertEqual(T.zoom(after: .zoomOut, from: 0.3), 0.25)
        XCTAssertEqual(T.zoom(after: .zoomOut, from: 0.25), 0.25)
        XCTAssertEqual(T.zoom(after: .fit, from: 5, fitScale: 0.3), 1)
        XCTAssertEqual(T.zoom(after: .percent200, from: 1, fitScale: 0.5), 4, accuracy: 1e-9)
        XCTAssertEqual(T.zoom(after: .percent100, from: 3, fitScale: 0.25), 4, accuracy: 1e-9)
        XCTAssertEqual(T.zoom(after: .percent50, from: 1, fitScale: 2), 0.25, accuracy: 1e-9)
        XCTAssertEqual(T.zoom(after: .percent200, from: 1, fitScale: 0.05), 16)
        XCTAssertEqual(T.zoom(after: .percent50, from: 1, fitScale: 4), 0.25)
        XCTAssertEqual(T.percent(zoom: 4, fitScale: 0.5, locale: Locale(identifier: "en_US")), "200%")
        XCTAssertEqual(T.percent(zoom: 1, fitScale: 0.333, locale: Locale(identifier: "en_US")), "33%")
        // French separates the sign (a no-break space): the locale's format, not a hard-coded "%".
        let french = T.percent(zoom: 4, fitScale: 0.5, locale: Locale(identifier: "fr_FR"))
        XCTAssertTrue(french.hasPrefix("200") && french.hasSuffix("%") && french != "200%", french)
        XCTAssertEqual(T.Step.allCases.map(\.id), ["images.zoom.fit", "images.zoom.50", "images.zoom.100", "images.zoom.200",
                                                    "images.zoom.out", "images.zoom.in"])
    }

    /// Apple Pencil: with "Only Draw with Apple Pencil" only the Pencil (or a pointer) edits and a finger pans; a palm
    /// or finger resting while the Pencil draws is ignored in either mode.
    func testStrokePointsCarryThePencil() {
        let style = CanvasStylus(force: 2, maximum: 4, altitude: .pi / 4, azimuth: 0)
        let points = ImagesEditorModel.strokePoints([.zero, CGPoint(x: 1, y: 2)], stylus: [nil, style])
        let numbers = { (value: ImagesJSON) -> [Double] in
            guard case .array(let items) = value else { return [] }
            return items.compactMap { if case .number(let number) = $0 { number } else { nil } }
        }
        XCTAssertEqual(numbers(points[0]), [0, 0])
        XCTAssertEqual(numbers(points[1]), [1, 2, style.pressure, style.tiltX, style.tiltY])
    }

    /// The Pencil's eraser switch goes back to the tool it left; on compact layouts it is Brush's Paint/Erase.
    @MainActor
    func testPencilSwitchesTools() async throws {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title: "Pencil", width: 64, height: 64, owner: owner)
        let model = ImagesEditorModel(snapshot: initial, owner: owner, coordinator: coordinator)
        addTeardownBlock { try? await coordinator.close(initial.version.project, owner: owner) }
        model.openTool(.move)
        model.pencil(.eraser)
        XCTAssertTrue(model.erasing)
        XCTAssertNotEqual(model.selectedTool, .move)
        model.pencil(.eraser)
        XCTAssertFalse(model.erasing)
        XCTAssertEqual(model.selectedTool, .move)
        model.pencil(.palette)
        XCTAssertEqual(model.selectedTool, .paint)
        model.pencil(.previousTool)
        XCTAssertEqual(model.selectedTool, .move)
    }

    func testPencilOnlyPolicy() {
        typealias I = ImagesCanvasInput
        XCTAssertEqual(I.role(touchType: .pencil, pencilOnly: true, pencilActive: false), .edit)
        XCTAssertEqual(I.role(touchType: .direct, pencilOnly: true, pencilActive: false), .pan)
        XCTAssertEqual(I.role(touchType: .direct, pencilOnly: true, pencilActive: true), .ignore)
        XCTAssertEqual(I.role(touchType: .indirectPointer, pencilOnly: true, pencilActive: false), .edit)
        XCTAssertEqual(I.role(touchType: .pencil, pencilOnly: false, pencilActive: false), .edit)
        XCTAssertEqual(I.role(touchType: .direct, pencilOnly: false, pencilActive: false), .edit)
        XCTAssertEqual(I.role(touchType: .direct, pencilOnly: false, pencilActive: true), .ignore)
        XCTAssertEqual(I.role(touchType: .pencil, pencilOnly: true, pencilActive: true), .ignore)
    }

    func testToolAndCommandSymbolsAreDistinct() {
        let symbols = ImagesTool.supported.map(\.symbol) + ImagesCommand.supported.map(\.symbol)
        XCTAssertEqual(Set(symbols).count, ImagesTool.supported.count + ImagesCommand.supported.count)
        XCTAssertFalse(symbols.contains("ellipsis"))
    }

    @MainActor func testToolStripShowsOnlyWholeTiles() {
        // Every tool fits: tiles keep their natural width.
        XCTAssertEqual(SenkoToolStrip.slot(available: 800, natural: 64, count: 10), 64)
        // 370pt holds five whole 64pt tiles: each slot is 74pt and five fill the strip exactly.
        let slot = SenkoToolStrip.slot(available: 370, natural: 64, count: 10)
        XCTAssertEqual(slot, 74, accuracy: 0.001)
        XCTAssertEqual(370 / slot, 5, accuracy: 0.001)
        // Narrower than one tile still shows one whole tile; no width yet keeps the natural width.
        XCTAssertEqual(SenkoToolStrip.slot(available: 50, natural: 64, count: 10), 50)
        XCTAssertEqual(SenkoToolStrip.slot(available: -16, natural: 64, count: 10), 64)
    }

    func testSaveStateCopy() {
        XCTAssertEqual(ImagesChrome.saveStateText(busy: false, saved: true, failed: false), "Saved")
        XCTAssertEqual(ImagesChrome.saveStateText(busy: true, saved: true, failed: false), "Editing…")
        XCTAssertEqual(ImagesChrome.saveStateText(busy: false, saved: false, failed: false), "Editing…")
        XCTAssertEqual(ImagesChrome.saveStateText(busy: false, saved: false, failed: true), "Not saved")
        XCTAssertEqual(ImagesChrome.saveStateText(busy: true, saved: true, failed: true), "Not saved")
    }

    func testRenameTitleValidation() {
        XCTAssertNil(ImagesChrome.validTitle("  "))
        XCTAssertNil(ImagesChrome.validTitle(""))
        XCTAssertEqual(ImagesChrome.validTitle(" Harbor "), "Harbor")
    }

    func testImageSizeDraftValidationAndAspectLock() {
        var draft = ImagesImageSizeDraft(width: 4032, height: 3024)
        XCTAssertEqual(draft.width, "4032"); XCTAssertEqual(draft.height, "3024")
        XCTAssertTrue(draft.locked)
        draft.setWidth("2016")
        XCTAssertEqual(draft.height, "1512")
        XCTAssertEqual(draft.size?.0, 2016); XCTAssertEqual(draft.size?.1, 1512)
        draft.setHeight("756")
        XCTAssertEqual(draft.width, "1008")
        draft.locked = false
        draft.setWidth("500")
        XCTAssertEqual(draft.height, "756")
        for bad in ["0", "abc", "16385", ""] {
            draft.setWidth(bad)
            XCTAssertNil(draft.size, bad)
            XCTAssertNotNil(draft.message, bad)
        }
        draft.setWidth("16384"); draft.setHeight("1")
        XCTAssertNotNil(draft.size); XCTAssertNil(draft.message)
    }

    func testBlendModesMatchSharedJSON() throws {
        let rows = try SlidesSharedCases.json("shared/images/ui/blend-modes.json")["modes"].array
        XCTAssertEqual(rows.count, 11)
        XCTAssertEqual(ImagesBlendMode.all.count, rows.count)
        for (mode, row) in zip(ImagesBlendMode.all, rows) {
            XCTAssertEqual(mode.title, row["title"].text)
            XCTAssertEqual(mode.layer, row["layer"].text)
            XCTAssertEqual(mode.brush, row["brush"] == .null ? nil : row["brush"].text)
        }
    }

    func testBrushBlendsAreTheSevenEngineModes() {
        XCTAssertEqual(ImagesBlendMode.all.compactMap(\.brush),
                       ["normal", "multiply", "screen", "overlay", "darken", "lighten", "difference"])
    }

    func testCommandLabelsMatchSharedJSON() throws {
        let json = try SlidesSharedCases.json("shared/images/ui/command-labels.json")["commands"]
        guard case .object(let commands) = json else { return XCTFail("command-labels.json has no commands") }
        XCTAssertEqual(Set(commands.keys), Set(ImagesCommandLabels.shared.commands.keys))
        for (id, row) in commands {
            guard let entry = ImagesCommandLabels.shared.commands[id] else { continue }
            XCTAssertEqual(entry.title, row["title"].text, id)
            guard case .object(let params) = row["params"] else { XCTAssertTrue(entry.params.isEmpty, id); continue }
            XCTAssertEqual(Set(params.keys), Set(entry.params.keys), id)
            for (name, spec) in params {
                guard let param = entry.params[name] else { continue }
                XCTAssertEqual(param.label, spec["label"].text, "\(id).\(name)")
                XCTAssertEqual(param.min, spec["min"] == .null ? nil : spec["min"].number, "\(id).\(name) min")
                XCTAssertEqual(param.max, spec["max"] == .null ? nil : spec["max"].number, "\(id).\(name) max")
                XCTAssertEqual(param.step, spec["step"] == .null ? nil : spec["step"].number, "\(id).\(name) step")
                XCTAssertEqual(param.unit, spec["unit"] == .null ? nil : spec["unit"].text, "\(id).\(name) unit")
            }
        }
    }

    /// History rows: every engine step label Photos emits has a display title (src/shared/images/ui/history-labels.json,
    /// which the Android twin reads too); an agent batch ("Senko Edit", the agents' contract) shows as Senko's own step.
    func testHistoryLabelsMatchSharedJSON() throws {
        let json = try SlidesSharedCases.json("shared/images/ui/history-labels.json")["labels"]
        guard case .object(let labels) = json else { return XCTFail("history-labels.json has no labels") }
        XCTAssertGreaterThan(labels.count, 150)
        XCTAssertEqual(Set(labels.keys), Set(ImagesHistoryLabels.all.keys))
        for (engine, row) in labels {
            XCTAssertEqual(ImagesHistoryLabels.all[engine]?.title, row["title"].text, engine)
            XCTAssertEqual(ImagesHistoryLabels.all[engine]?.senko, row["senko"].flag, engine)
        }
        XCTAssertEqual(ImagesHistoryLabels.all.filter(\.value.senko).map(\.key), ["Senko Edit"])
        XCTAssertEqual(ImagesHistoryLabels.all["Senko Edit"]?.title, "Senko edit")
        XCTAssertEqual(ImagesHistoryLabels.all["Brightness/Contrast"]?.title, "Brightness and contrast")
        XCTAssertNil(ImagesHistoryLabels.all["A Future Step"])

        // Oldest first, the current step last of the past; the redo steps (next first) below it.
        let rows = ImagesHistoryLabels.rows(history: ["Open", "Fill", "Senko Edit"], redo: ["Invert", "A Future Step"])
        XCTAssertEqual(rows.map(\.index), [0, 1, 2, 3, 4])
        XCTAssertEqual(rows.map(\.state), [.past, .past, .current, .redo, .redo])
        XCTAssertEqual(rows.map(\.title), ["Open", "Fill", "Senko edit", "Invert", nil])
        XCTAssertEqual(rows.map(\.senko), [false, false, true, false, false])
        XCTAssertEqual(rows[4].label, "A Future Step", "An unknown label shows verbatim")
        XCTAssertEqual(rows[3].id, "images.history.row.3")
    }

    /// The wide panel's tabs keep their ids and English titles now that EditorPanelTabs draws them.
    func testPanelTabsKeepIdsAndTitles() {
        XCTAssertEqual(ImagesPanelTab.allCases.map(\.testID), ["images.panel.tab.properties", "images.panel.tab.history"])
        XCTAssertEqual(ImagesPanelTab.allCases.map(\.title), ["Properties", "History"])
        XCTAssertEqual(ImagesPanelTab.allCases.map(\.symbol), ["slider.horizontal.3", "clock.arrow.circlepath"])
    }

    func testCommandFormUsesSliderForRangedParams() {
        let labels = ImagesCommandLabels(commands: ["filter.x": .init(title: "X", params: [
            "radius": .init(label: "Radius", min: 0, max: 10, step: 0.5, unit: "px"),
            "flag": .init(label: "Flag")])])
        let fields = ImagesParameter.fields(#"{"radius":0..10=2,"flag":bool=true,"points":json,"mode":"a|b","seed":number=0}"#)
        let controls = fields.map { ImagesParameter.control(for: $0, command: "filter.x", labels: labels) }
        XCTAssertEqual(controls[0], .slider(0...10, step: 0.5, unit: "px"))
        XCTAssertEqual(controls[1], .toggle)
        XCTAssertEqual(controls[2], .advanced)
        XCTAssertEqual(controls[3], .choice(["a", "b"]))
        XCTAssertEqual(controls[4], .number)
        // An un-curated command keeps plain fields: no slider without a curated range.
        XCTAssertEqual(ImagesParameter.control(for: fields[0], command: "filter.other", labels: labels), .number)
        XCTAssertEqual(fields[0].defaultNumber, 2)
        XCTAssertEqual(fields[1].defaultBool, true)
        XCTAssertNil(fields[4].defaultNumber)
    }

    func testCommandLabelFallbacksKeepGeneratedNames() {
        let labels = ImagesCommandLabels.shared
        XCTAssertEqual(labels.label(command: "filter.blur.gaussianBlur", param: "radius"), "Radius")
        XCTAssertEqual(labels.label(command: "layer.unknown", param: "maxSize"), "Max Size")
        XCTAssertNil(labels.range(command: "layer.unknown", param: "maxSize"))
        let range = labels.range(command: "filter.blur.gaussianBlur", param: "radius")
        XCTAssertEqual(range?.0, 0.1...250)
        XCTAssertEqual(range?.1, 0.1)
    }

    func testSearchFindsCuratedTitlesLocalizedAndEnglish() throws {
        let command = try JSONDecoder().decode(ImagesRegisteredCommand.self, from: Data(
            #"{"id":"image.adjustments.brightnessContrast","label":"Brightness/Contrast…","menu":[],"params":"{}","enabled":true,"disabledReason":null,"journal":true}"#.utf8))
        let labels = ImagesCommandLabels.shared
        XCTAssertTrue(labels.matches(command, query: "brightness and"))
        XCTAssertTrue(labels.matches(command, query: "CONTRAST"))
        XCTAssertTrue(labels.matches(command, query: "helligkeit", localize: { _ in "Helligkeit und Kontrast" }))
        XCTAssertTrue(labels.matches(command, query: ""))
        XCTAssertFalse(labels.matches(command, query: "sepia"))
    }

    func testSliderRangesAreUsableOnAPhone() {
        for (id, entry) in ImagesCommandLabels.shared.commands {
            for (name, p) in entry.params {
                guard let lo = p.min, let hi = p.max, let step = p.step else { continue }
                if step < 1 { XCTAssertGreaterThanOrEqual((hi - lo) / step, 10, "\(id).\(name)") }
                if p.unit == "px" { XCTAssertLessThanOrEqual(hi - lo, 500, "\(id).\(name) px span") }
            }
        }
        XCTAssertNil(ImagesCommandLabels.shared.range(command: "filter.other.custom", param: "scale"))
    }

    /// The pasteboard and checkerboard are the editor's only colours outside SenkoColor; they mirror
    /// src/shared/images/ui/canvas-colors.json, which Android reads too.
    func testCanvasColorsMatchSharedJSON() throws {
        let json = try SlidesSharedCases.json("shared/images/ui/canvas-colors.json")
        for key in ["pasteboard", "checkerA", "checkerB"] {
            XCTAssertEqual(ImagesCanvasStyle.hex[key], [json[key]["light"].text, json[key]["dark"].text], key)
        }
        XCTAssertEqual(Set(ImagesCanvasStyle.hex.keys), ["pasteboard", "checkerA", "checkerB"])
        XCTAssertEqual(Double(ImagesCanvasStyle.square), json["square"].number)
        XCTAssertEqual(Double(ImagesCanvasStyle.thumbnailSquare), json["thumbnailSquare"].number)
    }

    /// The Add slot shows on a blank image only: one layer, History empty, and a flat picture.
    func testBlankRule() {
        XCTAssertTrue(ImagesBlankRule.isBlank(layerCount: 1, canUndo: false, canRedo: false, uniform: true))
        XCTAssertFalse(ImagesBlankRule.isBlank(layerCount: 2, canUndo: false, canRedo: false, uniform: true))
        XCTAssertFalse(ImagesBlankRule.isBlank(layerCount: 1, canUndo: true, canRedo: false, uniform: true))
        XCTAssertFalse(ImagesBlankRule.isBlank(layerCount: 1, canUndo: false, canRedo: true, uniform: true))
        XCTAssertFalse(ImagesBlankRule.isBlank(layerCount: 1, canUndo: false, canRedo: false, uniform: false))
        XCTAssertFalse(ImagesBlankRule.isBlank(layerCount: 0, canUndo: false, canRedo: false, uniform: true))
    }

    /// The slot never blocks drawing: with a canvas tool open the canvas takes the touch.
    func testSlotTakesTouchesOnlyWithoutACanvasTool() {
        XCTAssertTrue(ImagesBlankRule.slotTakesTouches(tool: nil))
        for tool: ImagesTool.Inspector in [.adjustments, .effects, .layers, .channels, .commands, .image] {
            XCTAssertTrue(ImagesBlankRule.slotTakesTouches(tool: tool), tool.rawValue)
        }
        for tool: ImagesTool.Inspector in [.move, .selection, .crop, .paint, .erase, .text, .paths] {
            XCTAssertFalse(ImagesBlankRule.slotTakesTouches(tool: tool), tool.rawValue)
        }
    }

    /// The slot fits inside the document on screen, or is not drawn.
    func testSlotWidthFitsTheDocument() {
        XCTAssertEqual(ImagesBlankRule.slotWidth(document: CGSize(width: 420, height: 280)), 300)
        XCTAssertEqual(ImagesBlankRule.slotWidth(document: CGSize(width: 200, height: 300)), 176)
        XCTAssertNil(ImagesBlankRule.slotWidth(document: CGSize(width: 143, height: 300)))
        XCTAssertNil(ImagesBlankRule.slotWidth(document: CGSize(width: 400, height: 95)))
    }

    /// A 16 x 16 grid of samples (x = i*w/16, y = j*h/16) compared to the first; transparent pixels match whatever their RGB.
    func testUniformSamples() {
        func buffer(_ pixel: [UInt8]) -> [UInt8] { Array((0..<(64 * 64)).map { _ in pixel }.joined()) }
        var flat = buffer([200, 180, 150, 255])
        XCTAssertTrue(ImagesBlankRule.isUniform(rgba: Data(flat), width: 64, height: 64))
        let at = (32 * 64 + 32) * 4
        flat[at] = 10
        XCTAssertFalse(ImagesBlankRule.isUniform(rgba: Data(flat), width: 64, height: 64))
        var clear = buffer([0, 0, 0, 0])
        XCTAssertTrue(ImagesBlankRule.isUniform(rgba: Data(clear), width: 64, height: 64))
        clear[at] = 90 // still fully transparent
        XCTAssertTrue(ImagesBlankRule.isUniform(rgba: Data(clear), width: 64, height: 64))
        clear[at + 3] = 1
        XCTAssertFalse(ImagesBlankRule.isUniform(rgba: Data(clear), width: 64, height: 64))
        XCTAssertFalse(ImagesBlankRule.isUniform(rgba: Data(), width: 64, height: 64))
    }

    // MARK: The bar under the canvas

    /// One row with the layer's name; a narrow phone drops the name; accessibility sizes stack the zoom on a second row.
    func testCanvasBarArrangement() {
        typealias R = ImagesCanvasBarRules
        XCTAssertEqual(R.arrangement(width: 393, accessibility: false), .row)
        XCTAssertEqual(R.arrangement(width: 466, accessibility: false), .row)
        XCTAssertEqual(R.arrangement(width: 340, accessibility: false), .row)
        XCTAssertEqual(R.arrangement(width: 320, accessibility: false), .rowNoName)
        XCTAssertEqual(R.arrangement(width: 393, accessibility: true), .stacked)
        XCTAssertEqual(R.arrangement(width: 320, accessibility: true), .stacked)
        // Stacked (large text) drops the name too: the chip is its thumbnail and chevron (its label still names the layer).
        XCTAssertTrue(R.Arrangement.row.showsName)
        XCTAssertFalse(R.Arrangement.rowNoName.showsName)
        XCTAssertFalse(R.Arrangement.stacked.showsName)
    }

    /// The wide bar keeps the percentage and Fit at any width; the slider, then Zoom out/in as buttons, need room.
    func testWideBarArrangement() {
        typealias R = ImagesCanvasBarRules
        XCTAssertEqual(R.wideArrangement(width: 804), .full)
        XCTAssertEqual(R.wideArrangement(width: 420), .full)
        XCTAssertEqual(R.wideArrangement(width: 324), .noSlider)
        XCTAssertEqual(R.wideArrangement(width: 279), .minimal)
    }

    /// The percentage toggles Fit and 100% (one image pixel per point).
    func testPercentTapTogglesFitAndActualPixels() {
        typealias R = ImagesCanvasBarRules
        XCTAssertEqual(R.percentTap(zoom: 1, pan: .zero, fitScale: 0.5), 2, accuracy: 1e-9)
        XCTAssertEqual(R.percentTap(zoom: 2, pan: .zero, fitScale: 0.5), 1)
        XCTAssertEqual(R.percentTap(zoom: 1, pan: CGSize(width: 12, height: 0), fitScale: 0.5), 1)
        // A tiny fit still lands inside the zoom range.
        XCTAssertEqual(R.percentTap(zoom: 1, pan: .zero, fitScale: 0.01), ImagesCanvasTools.maxZoom)
    }

    func testAddPillFilledOnlyWhileBlank() {
        XCTAssertTrue(ImagesCanvasBarRules.addFilled(blank: true))
        XCTAssertFalse(ImagesCanvasBarRules.addFilled(blank: false))
    }

    /// No layer selected: the chip has no title of its own and shows "Layers".
    func testChipTitleFallsBackToLayers() {
        XCTAssertNil(ImagesCanvasBarRules.chipTitle(layerName: nil))
        XCTAssertNil(ImagesCanvasBarRules.chipTitle(layerName: ""))
        XCTAssertEqual(ImagesCanvasBarRules.chipTitle(layerName: "Background"), "Background")
    }

    /// The + Add pill, the blank slot and the Layers + list the same items, in this order, from one definition; each has
    /// an icon, and the existing ids keep their names.
    @MainActor
    func testAddMenuIsOneDefinition() {
        let kinds = ImagesLayersPanel.adjustments.map(\.kind)
        let entries = ImagesAddMenu.entries(enabledCommands: Set(kinds.map { "layer.newAdjustmentLayer.\($0)" }))
        XCTAssertEqual(entries.map(\.id), ["images.addImage", "images.layers.add.layer", "images.layers.add.text",
                                           "images.layers.add.adjustment", "images.layers.add.group"])
        XCTAssertEqual(entries[0].children.map(\.action), [.photo, .file])
        XCTAssertEqual(entries[1].action, .layer)
        XCTAssertEqual(entries[2].action, .text)
        XCTAssertEqual(entries[3].children.map(\.id), kinds.map { "images.layers.add.\($0)" })
        XCTAssertEqual(entries[4].action, .group)
        let all = entries + entries.flatMap(\.children)
        for entry in all { XCTAssertFalse(entry.symbol.isEmpty, entry.id); XCTAssertFalse(entry.title.isEmpty, entry.id) }
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "One id per item")
        // Only the adjustments the engine offers right now.
        let some = ImagesAddMenu.entries(enabledCommands: ["layer.newAdjustmentLayer.curves"])
        XCTAssertEqual(some[3].children.map(\.id), ["images.layers.add.curves"])
    }

    /// The blank slot takes only a tap: every touch on it lands on the canvas's touch surface (so a pinch, a pan, a
    /// double tap and a long press do what they do on the bare canvas), which opens the Add menu for a tap inside it.
    @MainActor
    func testBlankSlotLeavesEveryGestureButATapToTheCanvas() {
        let view = ImagesCanvasTouchSurface.makeTouchView()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        view.slotRect = CGRect(x: 50, y: 150, width: 300, height: 100)
        view.slotShownRect = view.slotRect
        view.layoutIfNeeded()
        XCTAssertTrue(view.hitTest(CGPoint(x: 200, y: 200), with: nil) === view, "The slot never takes the touch itself")
        XCTAssertTrue(view.slotTapBegins(at: CGPoint(x: 200, y: 200)))
        XCTAssertFalse(view.slotTapBegins(at: CGPoint(x: 200, y: 300)))
        view.slotRect = nil
        XCTAssertFalse(view.slotTapBegins(at: CGPoint(x: 200, y: 200)))
        XCTAssertTrue(view.hitTest(CGPoint(x: 200, y: 200), with: nil) === view)
    }

    /// VoiceOver's "Add a photo" opens the Add menu whenever the slot is drawn, even while a canvas tool owns the touch
    /// (no tap rect); a tap needs the tap rect.
    @MainActor
    func testBlankSlotVoiceOverRequestIgnoresTheTouchRect() {
        let view = ImagesCanvasTouchSurface.makeTouchView()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        let drawn = CGRect(x: 50, y: 150, width: 300, height: 100)
        // No tool open: both open it.
        view.slotRect = drawn
        view.slotShownRect = drawn
        XCTAssertTrue(view.slotMenuOpens(request: true))
        XCTAssertTrue(view.slotMenuOpens(request: false))
        // Brush (or any canvas tool) open: the slot is still drawn, its tap rect is gone.
        view.slotRect = nil
        XCTAssertTrue(view.slotMenuOpens(request: true), "VoiceOver's action still opens the Add menu")
        XCTAssertFalse(view.slotMenuOpens(request: false), "a tap on the slot belongs to the tool")
        XCTAssertFalse(view.slotButton.isHidden, "the menu's anchor stays over the drawn slot")
        XCTAssertEqual(view.slotButton.frame, drawn)
        // No slot drawn: nothing opens.
        view.slotShownRect = nil
        XCTAssertFalse(view.slotMenuOpens(request: true))
        XCTAssertTrue(view.slotButton.isHidden)
    }

    /// Task 4: the Properties pane with no tool open counts every layer, nested ones included (a group and its two
    /// children are three), and none without a document.
    func testNoToolPaneLayerCountCountsNestedLayers() throws {
        let json = """
        {"name":"Tree","width":3000,"height":2000,"mode":"RGB","depth":8,"activeLayer":3,"canUndo":false,"canRedo":false,
         "history":["New"],"hasSelection":false,"revision":1,"warnings":[],
         "layers":[{"id":5,"name":"Group 1","kind":"Group","visible":true,"opacity":1,"blend":"Pass Through","hasMask":false,
           "selected":false,"children":[
            {"id":3,"name":"Sky","kind":"Pixel","visible":true,"opacity":1,"blend":"Normal","hasMask":false,"selected":true},
            {"id":4,"name":"Tone","kind":"Pixel","visible":true,"opacity":1,"blend":"Normal","hasMask":false,"selected":false}]}]}
        """
        let document = try JSONDecoder().decode(ImagesDocument.self, from: Data(json.utf8))
        XCTAssertEqual(ImagesNoToolPane.layerCount(document), 3)
        XCTAssertEqual(ImagesNoToolPane.layerCount(nil), 0)
        // The header's own format, digits grouped as the locale groups them.
        XCTAssertEqual(ImagesNoToolPane.sizeText(width: 3000, height: 2000, locale: Locale(identifier: "en_US")), "3,000 × 2,000 px")
        XCTAssertEqual(ImagesNoToolPane.sizeText(width: 64, height: 48, locale: Locale(identifier: "en_US")), "64 × 48 px")
    }

    /// The four Add tiles: Photos, Files, Layer, Text in that order, each doing what the shared Add menu's item does
    /// (same action, same icon), so the pane never wires its own add.
    @MainActor
    func testNoToolPaneTilesUseTheAddMenu() {
        let tiles = ImagesNoToolPane.tiles
        XCTAssertEqual(tiles.map(\.id), ["images.properties.add.photos", "images.properties.add.files",
                                          "images.properties.add.layer", "images.properties.add.text"])
        // The tiles' ids are their own: none is an Add menu item's id.
        func ids(_ entries: [ImagesAddMenu.Entry]) -> [String] { entries.flatMap { [$0.id] + ids($0.children) } }
        XCTAssertTrue(Set(tiles.map(\.id)).isDisjoint(with: ids(ImagesAddMenu.entries(enabledCommands: []))))
        XCTAssertEqual(tiles.map(\.action), [.photo, .file, .layer, .text])
        func flatten(_ entries: [ImagesAddMenu.Entry]) -> [ImagesAddMenu.Entry] { entries.flatMap { [$0] + flatten($0.children) } }
        let menu = flatten(ImagesAddMenu.entries(enabledCommands: []))
        for tile in tiles {
            let item = menu.first { $0.action == tile.action }
            XCTAssertEqual(item?.symbol, tile.symbol, tile.id)
        }
    }

    /// Where the pane shows: with no tool open on the wide layout's Properties and on a fold's flat half; never on the
    /// phone (nothing new there) and never while a tool is open.
    func testNoToolPaneShowsOnWideAndTabletopOnly() {
        XCTAssertTrue(ImagesNoToolPane.shows(layout: .wide, tool: nil))
        XCTAssertTrue(ImagesNoToolPane.shows(layout: .tabletop, tool: nil))
        XCTAssertFalse(ImagesNoToolPane.shows(layout: .compact, tool: nil))
        XCTAssertFalse(ImagesNoToolPane.shows(layout: .wide, tool: .paint))
        XCTAssertFalse(ImagesNoToolPane.shows(layout: .tabletop, tool: .layers))
    }
    // MARK: Task 10: list rows with category icons; the bar and the band

    /// The command-icon table equals src/shared/images/ui/command-icons.json's `ios` column (Android reads the same file).
    func testCommandIconsMatchSharedJSON() throws {
        let json = try SlidesSharedCases.json("shared/images/ui/command-icons.json")
        guard case .object(let categories) = json["categories"] else { return XCTFail("command-icons.json has no categories") }
        XCTAssertEqual(Set(categories.keys), Set(ImagesCommandIcons.categories.keys))
        for (group, row) in categories { XCTAssertEqual(ImagesCommandIcons.categories[group], row["ios"].text, group) }
        XCTAssertEqual(ImagesCommandIcons.fallback.filter, json["fallback"]["filter"]["ios"].text)
        XCTAssertEqual(ImagesCommandIcons.fallback.adjustment, json["fallback"]["adjustment"]["ios"].text)
        XCTAssertEqual(ImagesCommandIcons.fallback.other, json["fallback"]["other"]["ios"].text)
        // Every glyph is a real SF Symbol.
        for symbol in Array(ImagesCommandIcons.categories.values) + [ImagesCommandIcons.fallback.filter,
                                                                     ImagesCommandIcons.fallback.adjustment, ImagesCommandIcons.fallback.other] {
            XCTAssertNotNil(UIImage(systemName: symbol), symbol)
        }
    }

    /// Every group heading the Effects, Adjust and More lists show for the engine's registry (as the catalog groups
    /// them) has its own category icon; the table is keyed by the group's full menu path, which More shows as is and
    /// Effects and Adjust show without the part their panel already says.
    func testCommandIconsCoverEveryCatalogGroup() async throws {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let first = try await coordinator.create(title: "Icons", width: 8, height: 8, owner: owner)
        addTeardownBlock { try? await coordinator.close(first.version.project, owner: owner) }
        let commands = try await coordinator.commands(first.version.project).filter(\.listable)
        var missing: Set<String> = [], shown = 0
        for prefix in ["filter.", "image.adjustments", ""] {
            for group in ImagesCommandCatalog.groups(commands.filter { $0.id.hasPrefix(prefix) }, prefix: prefix) {
                shown += 1
                // Commands outside the menus (an empty path) show under no heading; they take their family's glyph.
                guard let menu = group.items.first?.menu, !menu.isEmpty else { continue }
                if ImagesCommandIcons.categories[ImagesCommandIcons.key(menu: menu)] == nil { missing.insert(ImagesCommandIcons.key(menu: menu)) }
            }
        }
        XCTAssertGreaterThan(shown, 10)
        XCTAssertEqual(missing.sorted(), [], "Catalog groups with no category icon")
    }

    /// A group the table doesn't know takes its family's glyph: Effects', Adjust's, or More's.
    func testCommandIconFallsBackByFamily() throws {
        XCTAssertEqual(ImagesCommandIcons.symbol(menu: ["Nowhere"], id: "filter.x.y"), ImagesCommandIcons.fallback.filter)
        XCTAssertEqual(ImagesCommandIcons.symbol(menu: [], id: "image.adjustments.x"), ImagesCommandIcons.fallback.adjustment)
        XCTAssertEqual(ImagesCommandIcons.symbol(menu: ["Nowhere", "At all"], id: "layer.x"), ImagesCommandIcons.fallback.other)
        XCTAssertEqual(ImagesCommandIcons.fallback.filter, "camera.filters")
        XCTAssertEqual(ImagesCommandIcons.fallback.adjustment, "slider.horizontal.3")
        XCTAssertEqual(ImagesCommandIcons.fallback.other, "wand.and.rays")
        let (group, symbol) = try XCTUnwrap(ImagesCommandIcons.categories.first)
        XCTAssertEqual(ImagesCommandIcons.symbol(menu: group.components(separatedBy: " › "), id: "filter.x.y"), symbol)
    }

    /// The catalog's groups: the menu path less what the panel already says, in the registry's order.
    func testCatalogGroupsDropTheImpliedMenu() throws {
        let json = #"""
        [{"id":"filter.blur.a","label":"A","menu":["Filter","Blur"],"params":"{}","enabled":true,"journal":true},
         {"id":"filter.noise.b","label":"B","menu":["Filter","Noise"],"params":"{}","enabled":true,"journal":true},
         {"id":"filter.blur.c","label":"C","menu":["Filter","Blur"],"params":"{}","enabled":true,"journal":true},
         {"id":"image.adjustments.d","label":"D","menu":["Image","Adjustments"],"params":"{}","enabled":true,"journal":true}]
        """#
        let commands = try JSONDecoder().decode([ImagesRegisteredCommand].self, from: Data(json.utf8))
        let effects = ImagesCommandCatalog.groups(commands.filter { $0.id.hasPrefix("filter.") }, prefix: "filter.")
        XCTAssertEqual(effects.map(\.heading), ["Blur", "Noise"])
        XCTAssertEqual(effects.map { $0.items.map(\.id) }, [["filter.blur.a", "filter.blur.c"], ["filter.noise.b"]])
        XCTAssertEqual(ImagesCommandCatalog.groups(commands, prefix: "").map(\.heading),
                       ["Filter › Blur", "Filter › Noise", "Image › Adjustments"])
        XCTAssertEqual(ImagesCommandCatalog.groups(Array(commands.suffix(1)), prefix: "image.adjustments").map(\.heading), [""])
        XCTAssertEqual(ImagesCommandIcons.key(menu: ["Filter", "Blur"]), "Filter › Blur")
    }

    /// The shared list row: a 44-pt row, a 24-pt icon.
    func testListRowMetrics() {
        XCTAssertEqual(ImagesListRow<EmptyView>.minHeight, 44)
        XCTAssertEqual(ImagesListRow<EmptyView>.iconWidth, 24)
    }

    /// On a phone the bar under the canvas steps aside while Layers is open (its chip opens Layers; the panel has its
    /// own +), giving the canvas its room back. Wide and tabletop always show it.
    func testCanvasBarHidesOnThePhoneWhileLayersIsOpen() {
        typealias R = ImagesCanvasBarRules
        XCTAssertFalse(R.shows(layout: .compact, tool: .layers))
        XCTAssertTrue(R.shows(layout: .compact, tool: nil))
        XCTAssertTrue(R.shows(layout: .compact, tool: .paint))
        XCTAssertTrue(R.shows(layout: .wide, tool: .layers))
        XCTAssertTrue(R.shows(layout: .tabletop, tool: .layers))
    }

    /// The floating options bar's band is reserved only while that bar shows: with none the image fits the whole canvas.
    /// When the band comes or goes, Fit refits, and any other zoom keeps its real scale.
    func testFitBandOnlyWhileTheOptionsBarShows() {
        typealias T = ImagesCanvasTools
        XCTAssertTrue(T.hasOptions(tool: .paint, sampling: false))
        XCTAssertTrue(T.hasOptions(tool: nil, sampling: true))
        XCTAssertFalse(T.hasOptions(tool: nil, sampling: false))
        XCTAssertFalse(T.hasOptions(tool: .layers, sampling: false))
        XCTAssertEqual(T.band(optionsShown: true), T.band)
        XCTAssertEqual(T.band(optionsShown: false), 0)
        XCTAssertEqual(T.lift(band: 0), 0)
        let canvas = CGSize(width: 400, height: 300)
        let without = T.fit(canvas: canvas, image: CGSize(width: 1000, height: 1000), band: 0)
        let with = T.fit(canvas: canvas, image: CGSize(width: 1000, height: 1000), band: T.band)
        XCTAssertEqual(without, 0.284, accuracy: 1e-9)
        XCTAssertLessThan(with, without)
        // Fitted stays Fit; a chosen zoom keeps what it shows (the real scale).
        XCTAssertEqual(T.keepScale(zoom: 1, pan: .zero, from: with, to: without), 1)
        XCTAssertEqual(T.keepScale(zoom: 2, pan: .zero, from: with, to: without) * without, 2 * with, accuracy: 1e-9)
        XCTAssertEqual(T.keepScale(zoom: 1, pan: CGSize(width: 5, height: 0), from: with, to: without) * without, with, accuracy: 1e-9)
        XCTAssertEqual(T.keepScale(zoom: 16, pan: .zero, from: 1, to: 0.5), T.maxZoom)
    }

    /// New text and the brush start at a size that shows on the image: 48 pt and 24 px are hairlines on a phone photo.
    func testStartSizesFollowTheImage() {
        typealias S = ImagesStartSizes
        // Small images keep the old 48 pt; a 12-megapixel photo gets about a twelfth of its short side.
        XCTAssertEqual(S.textSize(width: 64, height: 64, resolution: 72), 48)
        XCTAssertEqual(S.textSize(width: 576, height: 800, resolution: nil), 48)
        XCTAssertEqual(S.textSize(width: 4032, height: 3024, resolution: 72), 252)
        // The engine draws a point as resolution / 72 pixels, so a 300 dpi file needs fewer points for the same height.
        XCTAssertEqual(S.textSize(width: 4032, height: 3024, resolution: 300), 60)
        XCTAssertEqual(S.textSize(width: 4032, height: 3024, resolution: 0), 252, "a file that says nothing is 72")
        XCTAssertEqual(S.textSizeLimit(width: 400, height: 300, resolution: 72), 300)
        XCTAssertEqual(S.textSizeLimit(width: 4032, height: 3024, resolution: 72), 1512)
        // Centred: the middle of the image, the baseline a little under it.
        let anchor = S.textAnchor(width: 4032, height: 3024, size: 252, resolution: 72)
        XCTAssertEqual(anchor.x, 2016)
        XCTAssertEqual(anchor.y, 1600)
        XCTAssertEqual(S.brushSize(width: 64, height: 64), 24)
        XCTAssertEqual(S.brushSize(width: 4032, height: 3024), 76)
        XCTAssertEqual(S.brushSize(width: 30000, height: 30000), 500)
    }

    /// A stroke on a layer with no pixels to paint (a photo that was added, text) brings a layer of its own; a pixel
    /// layer, a masked layer and a channel take the paint themselves.
    func testAStrokeGetsItsOwnLayerWhereThereAreNoPixels() {
        typealias P = ImagesPaintRules
        XCTAssertTrue(P.needsOwnLayer(kind: "Smart Object", hasMask: false, editsChannel: false))
        XCTAssertTrue(P.needsOwnLayer(kind: "Type", hasMask: false, editsChannel: false))
        XCTAssertFalse(P.needsOwnLayer(kind: "Pixel", hasMask: false, editsChannel: false))
        XCTAssertFalse(P.needsOwnLayer(kind: "Adjustment", hasMask: true, editsChannel: false))
        XCTAssertFalse(P.needsOwnLayer(kind: "Smart Object", hasMask: false, editsChannel: true))
        XCTAssertFalse(P.needsOwnLayer(kind: nil, hasMask: false, editsChannel: false), "no layer: the engine says so")
        XCTAssertTrue(P.editsChannel(quickMask: true, target: "composite"))
        XCTAssertTrue(P.editsChannel(quickMask: nil, target: "alpha"))
        XCTAssertFalse(P.editsChannel(quickMask: false, target: "layerMask"))
        XCTAssertFalse(P.editsChannel(quickMask: nil, target: nil))
    }

    /// An export says only what is news: a flat format merging the layers and a lossy one compressing are the format.
    func testExportNotesLeaveOutWhatTheFormatMeans() {
        let flattened = "3 layer(s) flattened; layers, masks and blend modes are not kept"
        XCTAssertEqual(ImagesChrome.exportNotes([flattened, "lossy compression"], format: "jpg"), [])
        XCTAssertEqual(ImagesChrome.exportNotes([flattened], format: "png"), [])
        XCTAssertEqual(ImagesChrome.exportNotes([flattened, "alpha will be discarded"], format: "jpg"), ["alpha will be discarded"])
        XCTAssertEqual(ImagesChrome.exportNotes([flattened], format: "tiff"), [flattened], "a TIFF could have kept them")
        XCTAssertEqual(ImagesChrome.exportFormats.first, ImagesChrome.shareFormat)
    }

    /// Crop offers the portrait ratios a phone photo is cut to, after the landscape ones, and a pick names its ratio on
    /// the canvas it is made on.
    @MainActor
    func testCropRatiosIncludePortrait() {
        XCTAssertEqual(ImagesEditorModel.cropAspects.map(\.key), ["free", "original", "1x1", "4x3", "3x2", "16x9", "3x4", "2x3", "9x16"])
        let canvas = CGSize(width: 3024, height: 4032)
        XCTAssertNil(ImagesEditorModel.cropRatio(key: "free", canvas: canvas))
        XCTAssertNil(ImagesEditorModel.cropRatio(key: "5x7", canvas: canvas))
        XCTAssertEqual(ImagesEditorModel.cropRatio(key: "original", canvas: canvas), 0.75)
        XCTAssertEqual(ImagesEditorModel.cropRatio(key: "9x16", canvas: canvas), 9.0 / 16)
        XCTAssertEqual(ImagesEditorModel.cropRatio(key: "3x4", canvas: canvas), 0.75)
    }

    /// Every picture from Photos arrives as "Photo": the second one is "Photo 2", and a number never pushes a title past
    /// the limit.
    func testImportedTitlesAreToldApart() {
        XCTAssertEqual(ImagesStore.uniqueTitle("Photo", taken: []), "Photo")
        XCTAssertEqual(ImagesStore.uniqueTitle("Photo", taken: ["Beach"]), "Photo")
        XCTAssertEqual(ImagesStore.uniqueTitle("Photo", taken: ["Photo"]), "Photo 2")
        XCTAssertEqual(ImagesStore.uniqueTitle("Photo", taken: ["Photo", "Photo 2", "Photo 4"]), "Photo 3")
        let long = String(repeating: "a", count: 120)
        let numbered = ImagesStore.uniqueTitle(long, taken: [long])
        XCTAssertEqual(numbered.count, 120)
        XCTAssertTrue(numbered.hasSuffix("a 2"))
    }
}
