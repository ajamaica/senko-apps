import XCTest
import UIKit
@testable import Senko

/// P3 hardware keyboard: the shortcut table mirrors src/shared/images/shortcuts/cases.json (Android reads it too), the
/// host stands down while a text input has the keys, and a busy editor swallows editing keys.
@MainActor
final class ImagesKeyCommandsTests: XCTestCase {
    private func temporaryStore() throws -> ImagesStore {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return ImagesStore(root: root)
    }

    /// A white Background with one pixel layer above it (active), one undoable step.
    private func model(_ title: String, addLayer: Bool = true) async throws -> ImagesEditorModel {
        let coordinator = ImagesCoordinator(store: try temporaryStore()), owner = UUID()
        let initial = try await coordinator.create(title: title, width: 64, height: 64, background: "white", owner: owner)
        let model = ImagesEditorModel(snapshot: initial, owner: owner, coordinator: coordinator)
        model.autosaveSleep = { _ in try await Task.sleep(for: .seconds(3600)) }
        addTeardownBlock { try? await coordinator.close(initial.version.project, owner: owner) }
        if addLayer { await model.run("layer.new.layer") }
        XCTAssertNil(model.error)
        return model
    }
    /// A key window in the test host's scene holding `views`.
    private func window(_ views: UIView...) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        for view in views { root.view.addSubview(view) }
        return window
    }

    /// A command's settings are open (after a refused Apply no field has the keys): keys that change the image do nothing,
    /// so they can't leave the settings behind. Undo, Redo and the tool keys stay until the settings hold a change; the view's
    /// other keys always do.
    func testAnOpenCommandKeepsEditingKeysFromTheImage() async throws {
        let model = try await model("Open command")
        let editing: [ImagesShortcutAction] = [.deleteLayer, .duplicateLayer, .selectAll]
        model.openTool(.layers)
        for action in editing { XCTAssertEqual(model.shortcutOutcome(action, typing: false), .run, "\(action), nothing open") }
        await model.run("select.all")
        XCTAssertEqual(model.shortcutOutcome(.deselect, typing: false), .run)
        model.openCommand(try XCTUnwrap(model.commands.first { $0.id == "image.canvasSize" }))
        let settings = try XCTUnwrap(model.commandSettings)
        for action in [ImagesShortcutAction.undo, .toolPaint, .toolErase] {
            XCTAssertEqual(model.shortcutOutcome(action, typing: false), .run, "\(action), nothing changed")
        }
        settings.values["width"] = "1x"
        await model.applyCommand()
        XCTAssertNotNil(settings.validation)
        for action in editing + [.deselect] {
            XCTAssertEqual(model.shortcutOutcome(action, typing: false), .swallow, "\(action)")
            XCTAssertEqual(model.shortcutOutcome(action, typing: true), .pass, "\(action) is the field's while typing")
        }
        for action in [ImagesShortcutAction.zoomFit, .zoomIn, .swapColors] {
            XCTAssertEqual(model.shortcutOutcome(action, typing: false), .run, "\(action)")
        }
        let tools = ImagesShortcutAction.allCases.filter { $0.tool != nil }
        XCTAssertEqual(tools.count, 7)
        for action in tools { XCTAssertEqual(model.shortcutOutcome(action, typing: false), .swallow, "\(action)") }
        // ⌘Z and the menu's Undo, as with nothing to undo.
        let host = ImagesKeyCommandHost.HostView()
        host.model = model
        let version = model.snapshot.version
        XCTAssertFalse(host.undoManager?.canUndo ?? true)
        XCTAssertFalse(host.canPerformAction(#selector(ImagesKeyCommandHost.HostView.undo(_:)), withSender: nil))
        for action in [ImagesShortcutAction.undo, .redo] + tools { host.perform(action) }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(model.commandSettings === settings)
        XCTAssertEqual(model.snapshot.version, version)
        XCTAssertFalse(settings.isStale)
        model.cancelCommand()
        XCTAssertEqual(model.shortcutOutcome(.undo, typing: false), .run)
        XCTAssertEqual(model.shortcutOutcome(.toolPaint, typing: false), .run)
        XCTAssertEqual(model.shortcutOutcome(.deleteLayer, typing: false), .run, "Closed: Delete clears the selection again")
    }

    /// ⌘Z and Edit › Undo on the host reach the engine's history only: its undo manager mirrors the model, and a stale
    /// action on the window's undo stack is never undone (nor enables Undo) when the engine has nothing to undo.
    func testHostOwnsUndo() async throws {
        let model = try await model("Undo", addLayer: false)
        let host = ImagesKeyCommandHost.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        let window = try window(host)
        XCTAssertTrue(host.becomeFirstResponder())
        var staleUndone = false
        let windowUndo = try XCTUnwrap(window.undoManager)
        windowUndo.registerUndo(withTarget: window) { _ in staleUndone = true }
        XCTAssertTrue(windowUndo.canUndo)

        let undo = try XCTUnwrap(host.undoManager)
        XCTAssertFalse(undo === windowUndo)
        XCTAssertFalse(model.snapshot.canUndo)
        XCTAssertFalse(undo.canUndo, "mirrors the model, not the window")
        XCTAssertFalse(undo.canRedo)
        XCTAssertNil(host.target(forAction: #selector(ImagesKeyCommandHost.HostView.undo(_:)), withSender: nil))
        XCTAssertFalse(UIApplication.shared.sendAction(#selector(ImagesKeyCommandHost.HostView.undo(_:)), to: nil, from: nil, for: nil))
        undo.undo()
        XCTAssertFalse(staleUndone)

        await model.run("layer.new.layer")
        let layers = layerCount(model)
        XCTAssertTrue(undo.canUndo)
        XCTAssertTrue(host.target(forAction: #selector(ImagesKeyCommandHost.HostView.undo(_:)), withSender: nil) as? UIView === host)
        XCTAssertTrue(UIApplication.shared.sendAction(#selector(ImagesKeyCommandHost.HostView.undo(_:)), to: nil, from: nil, for: nil))
        for _ in 0..<100 where layerCount(model) == layers { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(layerCount(model), layers - 1)
        XCTAssertTrue(undo.canRedo)
        XCTAssertFalse(staleUndone, "the window's stack is never touched")
    }

    /// The system menu's Edit › Duplicate duplicates the layer (never Deselect); ⌘D is Deselect and, with nothing
    /// selected, is still taken so that one press never comes back as the menu's Duplicate.
    func testMenuDuplicateDuplicatesLayer() async throws {
        typealias Host = ImagesKeyCommandHost.HostView
        XCTAssertEqual(Host.action(forStandardAction: #selector(UIResponderStandardEditActions.duplicate(_:))), .duplicateLayer)
        XCTAssertEqual(ImagesShortcuts.match(key: "d", modifiers: [.primary]), .deselect)
        let last = (action: ImagesShortcutAction.deselect, path: Host.Path.keyCommand, time: 10.0)
        XCTAssertTrue(Host.isSecondDelivery(.duplicateLayer, via: .standardAction, last: last, now: 10.05), "⌘D's second delivery")
        XCTAssertFalse(Host.isSecondDelivery(.duplicateLayer, via: .standardAction, last: last, now: 11))

        let model = try await model("Duplicate")
        let host = Host()
        host.model = model
        model.openTool(.move)
        XCTAssertEqual(model.snapshot.document?.hasSelection, false)
        XCTAssertEqual(host.outcome(.deselect), .swallow)
        XCTAssertTrue(host.canPerformAction(#selector(UIResponderStandardEditActions.duplicate(_:)), withSender: nil))
        let layers = layerCount(model)
        host.duplicate(nil)
        for _ in 0..<100 where layerCount(model) == layers { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(layerCount(model), layers + 1)
    }

    /// An on-screen keyboard going away (the Text panel's field) hands the keys back to the host, unless a field on
    /// screen still has them.
    func testKeyboardHideReclaimsKeys() async throws {
        let model = try await model("Keyboard", addLayer: false)
        let host = ImagesKeyCommandHost.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        let field = UITextField(frame: CGRect(x: 10, y: 20, width: 200, height: 40))
        _ = try window(field, host)
        XCTAssertTrue(field.becomeFirstResponder())
        NotificationCenter.default.post(name: UIResponder.keyboardDidHideNotification, object: nil)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(field.isFirstResponder, "a field on screen keeps the keys")
        _ = field.resignFirstResponder()
        XCTAssertFalse(host.isFirstResponder)
        NotificationCenter.default.post(name: UIResponder.keyboardDidHideNotification, object: nil)
        for _ in 0..<40 where !host.isFirstResponder { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(host.isFirstResponder)
    }
    private func layerCount(_ model: ImagesEditorModel) -> Int { model.snapshot.document?.flattenedLayers.count ?? 0 }

    func testKeyCommandsMatchSharedCases() throws {
        let json = try SlidesSharedCases.json("shared/images/shortcuts/cases.json")
        let rows = json["shortcuts"].array
        XCTAssertGreaterThanOrEqual(rows.count, 20)
        let expected = rows.map { row in
            [row["id"].text, row["key"].text, row["modifiers"].array.map(\.text).sorted().joined(separator: "+"),
             row["action"].text, row["scope"].text, row["title"].text, String(row["hidden"].flag)]
        }
        let actual = ImagesShortcuts.all.map { item in
            [item.id, item.key, item.modifiers.map(\.rawValue).sorted().joined(separator: "+"),
             item.action.rawValue, item.scope, item.title, String(item.hidden)]
        }
        XCTAssertEqual(actual, expected)
        XCTAssertEqual(Set(json["editing"].array.map(\.text)), Set(ImagesShortcutAction.allCases.filter(\.editing).map(\.rawValue)))
        guard case .object(let actions) = json["actions"] else { return XCTFail("cases.json has no actions") }
        XCTAssertEqual(Set(actions.keys), Set(ImagesShortcutAction.allCases.map(\.rawValue)), "every action is described")
        // Return and Esc stay the open bar's (Move, Crop, eyedropper): the host binds neither.
        let passKeys = Set(json["passThrough"].array.map { $0["key"].text })
        XCTAssertEqual(passKeys, ["enter", "escape"])
        XCTAssertTrue(ImagesShortcuts.all.allSatisfy { !passKeys.contains($0.key) })

        // One key command per key but forward delete (UIKit can't name ⌦; `pressesBegan` reads it), each listed one
        // with its localized discoverability title, the alternates hidden.
        let commands = ImagesKeyCommandHost.HostView.shortcutKeyCommands()
        let keyed = ImagesShortcuts.all.filter { $0.key != "delete" }
        XCTAssertEqual(commands.count, keyed.count)
        for (command, item) in zip(commands, keyed) {
            XCTAssertEqual(command.propertyList as? String, item.action.rawValue, item.id)
            XCTAssertEqual(command.input, ImagesKeyCommandHost.HostView.input(item.key), item.id)
            XCTAssertEqual(command.modifierFlags, OfficeKeyCommands.flags(item.modifiers), item.id)
            if item.hidden {
                XCTAssertNil(command.discoverabilityTitle, item.id)
                XCTAssertTrue(command.attributes.contains(.hidden), item.id)
            } else {
                XCTAssertEqual(command.discoverabilityTitle, String(localized: String.LocalizationValue(item.title)), item.id)
            }
        }
        XCTAssertEqual(ImagesKeyCommandHost.HostView.input("backspace"), "\u{8}")
        XCTAssertEqual(ImagesShortcuts.match(key: "v", modifiers: []), .toolMove)
        XCTAssertEqual(ImagesShortcuts.match(key: "z", modifiers: [.primary, .shift]), .redo)
        XCTAssertEqual(ImagesShortcuts.match(key: "delete", modifiers: []), .deleteLayer)
        XCTAssertNil(ImagesShortcuts.match(key: "v", modifiers: [.primary]))

        // docs/design/images-ios/shortcuts.md lists every id of the table.
        var dir = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent()
        while dir.path != "/", !FileManager.default.fileExists(atPath: dir.appendingPathComponent("docs/design/images-ios").path) {
            dir = dir.deletingLastPathComponent()
        }
        let doc = try String(contentsOf: dir.appendingPathComponent("docs/design/images-ios/shortcuts.md"), encoding: .utf8)
        for item in ImagesShortcuts.all { XCTAssertTrue(doc.contains("`\(item.id)`"), "shortcuts.md lists \(item.id)") }
    }

    /// While a text input has the keys (a layer rename: `textEditing`; or any on-screen field as first responder) the host
    /// offers no key commands at all and claims nothing, so V types "v" and ⌘Z reaches the field's own undo.
    func testToolKeysIgnoredWhileTyping() async throws {
        let model = try await model("Typing")
        let host = ImagesKeyCommandHost.HostView()
        host.model = model
        XCTAssertTrue(model.snapshot.canUndo)
        XCTAssertEqual(host.outcome(.toolMove), .run)
        XCTAssertEqual(host.outcome(.undo), .run)
        XCTAssertFalse(host.keyCommands?.isEmpty ?? true)

        // A layer's inline rename.
        model.textEditing = true
        XCTAssertEqual(host.keyCommands?.count ?? 0, 0, "no tool (or any) key commands while typing")
        for action in ImagesShortcutAction.allCases { XCTAssertEqual(host.outcome(action), .pass, action.rawValue) }
        XCTAssertFalse(host.canPerformAction(#selector(ImagesKeyCommandHost.HostView.undo(_:)), withSender: nil), "⌘Z is the field's")
        XCTAssertFalse(host.perform(.toolMove))
        XCTAssertNotEqual(model.selectedTool, .move)
        model.textEditing = false

        // Any text field on screen that is first responder (the Text tool's, a command form's).
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        let field = UITextField(frame: CGRect(x: 10, y: 10, width: 200, height: 40))
        root.view.addSubview(field)
        root.view.addSubview(host)
        XCTAssertTrue(field.becomeFirstResponder())
        XCTAssertEqual(host.keyCommands?.count ?? 0, 0)
        XCTAssertEqual(host.outcome(.toolPaint), .pass)
        XCTAssertEqual(host.outcome(.undo), .pass)
        XCTAssertFalse(host.canPerformAction(#selector(ImagesKeyCommandHost.HostView.undo(_:)), withSender: nil))
        _ = field.resignFirstResponder()
        XCTAssertEqual(host.outcome(.toolPaint), .run)

        // Not typing: V picks Move; Undo runs as the header's Undo.
        XCTAssertTrue(host.perform(.toolMove))
        XCTAssertEqual(model.selectedTool, .move)
        let layers = layerCount(model)
        XCTAssertTrue(host.perform(.undo))
        await model.waitUntilIdle()
        for _ in 0..<100 where layerCount(model) == layers { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(layerCount(model), layers - 1)
    }

    /// A busy editor (an engine call in flight) swallows editing keys (they run nothing, and don't fall through to the
    /// system); view keys (tools, zoom, swap colours) still work.
    func testBusyModelSwallowsEditingKeys() async throws {
        let model = try await model("Busy")
        let host = ImagesKeyCommandHost.HostView()
        host.model = model
        model.selectedTool = .move
        let revision = model.snapshot.version.revision
        model.busy = true
        for action in ImagesShortcutAction.allCases where action.editing {
            XCTAssertEqual(host.outcome(action), .swallow, action.rawValue)
            XCTAssertTrue(host.perform(action), action.rawValue)
        }
        XCTAssertTrue(host.canPerformAction(#selector(ImagesKeyCommandHost.HostView.undo(_:)), withSender: nil))
        XCTAssertEqual(host.outcome(.zoomIn), .run)
        XCTAssertEqual(host.outcome(.toolCrop), .run)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.snapshot.version.revision, revision, "nothing ran")
        model.busy = false
        XCTAssertEqual(host.outcome(.undo), .run)
    }

    /// One press delivered twice (its key command, then the iPadOS main menu's standard action) runs once; a new press
    /// by the same path, or a late one, runs again.
    func testOnePressRunsOnce() {
        typealias Host = ImagesKeyCommandHost.HostView
        let last = (action: ImagesShortcutAction.deleteLayer, path: Host.Path.keyCommand, time: 10.0)
        XCTAssertTrue(Host.isSecondDelivery(.deleteLayer, via: .standardAction, last: last, now: 10.05))
        XCTAssertFalse(Host.isSecondDelivery(.deleteLayer, via: .keyCommand, last: last, now: 10.05))
        XCTAssertFalse(Host.isSecondDelivery(.deleteLayer, via: .standardAction, last: last, now: 10.5))
        XCTAssertFalse(Host.isSecondDelivery(.selectAll, via: .standardAction, last: last, now: 10.05))
        XCTAssertFalse(Host.isSecondDelivery(.deleteLayer, via: .standardAction, last: nil, now: 10.05))
    }

    /// E: the Erase tool on wide layouts; on compact and tabletop (no Erase tool) Brush erasing, toggled while Brush is
    /// open. B always paints.
    func testEraseKeyFollowsLayout() async throws {
        let model = try await model("Erase")
        model.layoutMode = .wide
        model.performShortcut(.toolErase)
        XCTAssertEqual(model.selectedTool, .erase)
        XCTAssertTrue(model.erasing)
        model.performShortcut(.toolPaint)
        XCTAssertEqual(model.selectedTool, .paint)
        XCTAssertFalse(model.erasing)

        for layout in [ImagesLayoutMode.compact, .tabletop] {
            model.openTool(nil)
            model.erasing = false
            model.layoutMode = layout
            model.performShortcut(.toolErase)
            XCTAssertEqual(model.selectedTool, .paint, "\(layout)")
            XCTAssertTrue(model.erasing)
            model.performShortcut(.toolErase)
            XCTAssertEqual(model.selectedTool, .paint)
            XCTAssertFalse(model.erasing, "E toggles Brush's erase")
            model.performShortcut(.toolErase)
            model.performShortcut(.toolPaint)
            XCTAssertFalse(model.erasing, "B paints")
        }
        // X swaps the colours; a tool key for the open tool keeps it open.
        let (fore, back) = (model.brushColor, model.secondaryColor)
        model.performShortcut(.swapColors)
        XCTAssertEqual(model.brushColor, back)
        XCTAssertEqual(model.secondaryColor, fore)
        model.performShortcut(.toolText)
        model.performShortcut(.toolText)
        XCTAssertEqual(model.selectedTool, .text)
    }

    /// ⌘0 fits, ⌘1 is 100% (zoom = 1 / fitScale), ⌘= / ⌘− step within 0.25…16.
    func testZoomKeys() async throws {
        let model = try await model("Zoom")
        model.fitScale = 0.5
        model.pan = CGSize(width: 30, height: 10)
        model.performShortcut(.zoomActual)
        XCTAssertEqual(model.zoom, 2, accuracy: 0.0001)
        model.performShortcut(.zoomIn)
        XCTAssertEqual(model.zoom, 3, accuracy: 0.0001)
        model.performShortcut(.zoomOut)
        XCTAssertEqual(model.zoom, 2, accuracy: 0.0001)
        model.performShortcut(.zoomFit)
        XCTAssertEqual(model.zoom, 1)
        XCTAssertEqual(model.pan, .zero)
        for _ in 0..<20 { model.performShortcut(.zoomIn) }
        XCTAssertEqual(model.zoom, ImagesCanvasTools.maxZoom)
        for _ in 0..<40 { model.performShortcut(.zoomOut) }
        XCTAssertEqual(model.zoom, ImagesCanvasTools.minZoom)
    }

    /// Delete: with a selection, clears its pixels (`edit.clear`, which the registry offers); without one, deletes the
    /// active layer in Move or the Layers panel only (never the last layer). ⌘J duplicates; ⌘A / ⌘D select and deselect.
    func testDeleteDuplicateAndSelectionKeys() async throws {
        let model = try await model("Delete")
        XCTAssertTrue(model.commands.contains { $0.id == "edit.clear" }, "the engine registers edit.clear")
        let host = ImagesKeyCommandHost.HostView()
        host.model = model

        model.openTool(.paint)
        XCTAssertEqual(host.outcome(.deleteLayer), .pass, "Brush without a selection: Delete does nothing")
        model.openTool(.move)
        XCTAssertEqual(host.outcome(.duplicateLayer), .run)
        let layers = layerCount(model)
        await model.runShortcut(.duplicateLayer)
        XCTAssertEqual(layerCount(model), layers + 1)
        await model.runShortcut(.deleteLayer)
        XCTAssertEqual(layerCount(model), layers)
        model.openTool(.layers)
        XCTAssertEqual(host.outcome(.deleteLayer), .run)

        XCTAssertEqual(host.outcome(.selectAll), .run)
        await model.runShortcut(.selectAll)
        XCTAssertEqual(model.snapshot.document?.hasSelection, true)
        let history = model.snapshot.document?.history.count ?? 0
        XCTAssertEqual(host.outcome(.deleteLayer), .run)
        await model.runShortcut(.deleteLayer)
        XCTAssertNil(model.error)
        XCTAssertEqual(layerCount(model), layers, "a selection's Delete clears pixels, not the layer")
        XCTAssertEqual(model.snapshot.document?.history.count, history + 1)
        XCTAssertEqual(model.snapshot.document?.history.last, "Clear")
        await model.runShortcut(.deselect)
        XCTAssertEqual(model.snapshot.document?.hasSelection, false)
    }

    /// The host never brings up an on-screen keyboard of its own: a Layers menu (Blend, +) presented while it held the keys
    /// raised the software keyboard over the menu's lower items. Its input view is empty, with no assistant bar items.
    func testHostHasNoOnScreenKeyboard() {
        let host = ImagesKeyCommandHost.HostView()
        // It takes the keys (first responder) with a zero-size input view in place of the keyboard, the same one every
        // time, and takes no text: UIKit sees no text input at run time (no insertText, no hasText), so it shows no
        // keyboard for it.
        XCTAssertTrue(host.canBecomeFirstResponder)
        let input = host.inputView
        XCTAssertNotNil(input)
        XCTAssertEqual(input?.bounds.size, .zero)
        XCTAssertTrue(input === host.inputView, "one empty input view, not a new one each time")
        XCTAssertFalse(host.conforms(to: UIKeyInput.self))
        XCTAssertFalse(host.responds(to: #selector(UIKeyInput.insertText(_:))))
        XCTAssertFalse(host.responds(to: #selector(getter: UIKeyInput.hasText)))
        XCTAssertTrue(host.inputAssistantItem.leadingBarButtonGroups.isEmpty)
        XCTAssertTrue(host.inputAssistantItem.trailingBarButtonGroups.isEmpty)
    }
}
