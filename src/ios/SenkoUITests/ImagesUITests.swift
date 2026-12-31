import XCTest
import UIKit

final class ImagesUITests: XCTestCase {
    @MainActor
    func testPinchCancelsPaintAndPathsCreateNativeShapeControls() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(en)","-AppleLocale","en_US","-launchScreen","3",
                                "-permissionWelcomeCompletedV2","YES","-imagesTestFolder",UUID().uuidString]
        app.launch()
        openImages(app)
        XCTAssertTrue(app.buttons["images.library.add"].waitForExistence(timeout:10));app.buttons["images.library.add"].tap()
        XCTAssertTrue(app.buttons["images.library.create"].waitForExistence(timeout:5));app.buttons["images.library.create"].tap()
        XCTAssertTrue(app.buttons["Custom"].waitForExistence(timeout:5));app.buttons["Custom"].tap()
        for (label,value) in [("Image name","Vector study"),("Width in pixels","128"),("Height in pixels","96")] {
            let field = app.textFields[label];XCTAssertTrue(field.waitForExistence(timeout:5));field.tap()
            if let prior = field.value as? String {field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:prior.count))}
            field.typeText(value)
        }
        app.buttons["images.create.confirm"].tap()
        let canvas = app.descendants(matching:.any)["images.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout:10))
        selectTool("paint",in:app)
        XCTAssertFalse(app.buttons["images.undo"].isEnabled)
        // The Brush panel takes its room from the canvas as it opens: pinch once the picture stops moving.
        XCTAssertTrue(app.descendants(matching:.any)["images.inspector.paint"].firstMatch.waitForExistence(timeout:5))
        XCTAssertTrue(waitFor {
            let frame = canvas.frame;RunLoop.current.run(until:Date().addingTimeInterval(0.5));return canvas.frame == frame
        },"the canvas settles")
        canvas.pinch(withScale:1.2,velocity:1)
        XCTAssertFalse(app.buttons["images.undo"].isEnabled,"Pinch committed a paint stroke")
        XCTAssertTrue(app.buttons["images.zoom.fit"].waitForExistence(timeout:5));app.buttons["images.zoom.fit"].tap()
        selectTool("paths",in:app)
        for (index,point) in [CGVector(dx:0.2,dy:0.2),CGVector(dx:0.8,dy:0.2),CGVector(dx:0.2,dy:0.8)].enumerated() {
            canvas.coordinate(withNormalizedOffset:point).tap()
            let anchor = app.buttons["images.path.anchor.0.\(index)"]
            let strip = inspector(in: app)
            for _ in 0..<4 {
                if anchor.exists {break}
                strip.coordinate(withNormalizedOffset:CGVector(dx:0.02,dy:0.8)).press(forDuration:0.05,
                    thenDragTo:strip.coordinate(withNormalizedOffset:CGVector(dx:0.02,dy:0.25)),withVelocity:100,thenHoldForDuration:0.1)
            }
            XCTAssertTrue(anchor.waitForExistence(timeout:5))
        }
        tapInspector("Close contour",in:app)
        let path = XCTAttachment(screenshot:app.screenshot());path.name = "Native path anchors and contour";path.lifetime = .keepAlways;add(path)
        tapInspector("Create shape layer",in:app)
        selectTool("move",in:app)
        let actions = app.buttons["images.move.actions"]
        XCTAssertTrue(actions.waitForExistence(timeout:5));actions.tap()
        let position = app.buttons["images.move.position"]
        XCTAssertTrue(position.waitForExistence(timeout:5))
        position.tap()
        let apply = app.buttons["images.move.position.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout:5))
        let transform = XCTAttachment(screenshot:app.screenshot());transform.name = "Shape layer Position & size";transform.lifetime = .keepAlways;add(transform)
        apply.tap()
        XCTAssertTrue(waitFor { !apply.exists })
        app.buttons["images.editor.done"].tap()
    }

    /// P2 Move: drag the selected layer (its size chip follows), then scale it by a corner: a raster layer opens a
    /// pending transform whose ✓ commits it.
    @MainActor
    func testMoveToolDragsLayerWithHandles() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(en)","-AppleLocale","en_US","-launchScreen","3",
                                "-permissionWelcomeCompletedV2","YES","-imagesTestFolder",UUID().uuidString]
        app.launch()
        openImages(app)
        XCTAssertTrue(app.buttons["images.library.add"].waitForExistence(timeout:10));app.buttons["images.library.add"].tap()
        XCTAssertTrue(app.buttons["images.library.create"].waitForExistence(timeout:5));app.buttons["images.library.create"].tap()
        XCTAssertTrue(app.buttons["Custom"].waitForExistence(timeout:5));app.buttons["Custom"].tap()
        for (label,value) in [("Image name","Move study"),("Width in pixels","400"),("Height in pixels","300")] {
            let field = app.textFields[label];XCTAssertTrue(field.waitForExistence(timeout:5));field.tap()
            if let prior = field.value as? String {field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:prior.count))}
            field.typeText(value)
        }
        app.buttons["images.create.confirm"].tap()
        let canvas = app.descendants(matching:.any)["images.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout:10))
        // A layer of its own with a 24-px stroke across the middle: x 100…300, y 150 (±12).
        selectTool("layers",in:app)
        addLayer(in:app)
        selectTool("paint",in:app)
        canvas.coordinate(withNormalizedOffset:CGVector(dx:0.25,dy:0.5)).press(forDuration:0.05,
            thenDragTo:canvas.coordinate(withNormalizedOffset:CGVector(dx:0.75,dy:0.5)))
        XCTAssertTrue(waitFor { app.buttons["images.undo"].isEnabled })
        selectTool("move",in:app)
        XCTAssertTrue(app.buttons["images.canvas.tool.autoSelect"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["images.canvas.tool.snap"].exists)
        let chip = app.descendants(matching:.any)["images.move.chip"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout:5))
        // Aim from the chip, which sits centred 22 pt under the box and reads its size in pixels.
        let before = chip.frame
        let size = chip.label.split(whereSeparator: { !$0.isNumber }).compactMap { Double($0) }
        XCTAssertEqual(size.count, 2, chip.label)
        let scale = canvas.frame.width / 400, half = CGSize(width: size[0] * scale / 2, height: size[1] * scale / 2)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { origin.withOffset(CGVector(dx: x, dy: y)) }
        point(before.midX, before.midY - 22 - half.height).press(forDuration:0.05,
            thenDragTo:point(before.midX + 40, before.midY - 22 - half.height - 15))
        XCTAssertTrue(waitFor { chip.frame.midX > before.midX + 10 }, "The chip follows the moved layer: \(before) → \(chip.frame)")
        XCTAssertFalse(app.buttons["images.move.commit"].exists, "A move commits on release")
        let moved = XCTAttachment(screenshot:app.screenshot());moved.name = "Move with handles";moved.lifetime = .keepAlways;add(moved)
        // The bottom-right corner handle, dragged out.
        let after = chip.frame
        point(after.midX + half.width, after.midY - 22).press(forDuration:0.05,
            thenDragTo:point(after.midX + half.width + 30, after.midY - 22 + 30 * half.height / half.width))
        let commit = app.buttons["images.move.commit"]
        XCTAssertTrue(commit.waitForExistence(timeout:5), "Scaling a pixel layer waits for ✓")
        XCTAssertTrue(app.buttons["images.move.cancel"].exists)
        let pending = XCTAttachment(screenshot:app.screenshot());pending.name = "Pending transform with apply and cancel";pending.lifetime = .keepAlways;add(pending)
        commit.tap()
        XCTAssertTrue(waitFor { !commit.exists })
        // The layer's actions live behind one ⋯ menu.
        let actions = app.buttons["images.move.actions"]
        XCTAssertTrue(actions.waitForExistence(timeout:5)); actions.tap()
        let flip = app.buttons["images.move.flipH"]
        XCTAssertTrue(flip.waitForExistence(timeout:5))
        for id in ["images.move.position","images.move.flipV","images.move.rotate90"] { XCTAssertTrue(app.buttons[id].exists, id) }
        XCTAssertFalse(app.buttons["images.move.contents"].exists, "Edit Contents is for Smart Objects")
        let menu = XCTAttachment(screenshot:app.screenshot());menu.name = "Move actions menu open";menu.lifetime = .keepAlways;add(menu)
        flip.tap()
        XCTAssertTrue(waitFor { !flip.exists })
        app.buttons["images.editor.done"].tap()
    }

    /// P2 Crop: the frame opens on the canvas, 1:1 frames the middle square, ✓ applies it and leaves ✓ disabled again.
    @MainActor
    func testCropFrameAspectAndApply() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(en)","-AppleLocale","en_US","-launchScreen","3",
                                "-permissionWelcomeCompletedV2","YES","-imagesTestFolder",UUID().uuidString]
        app.launch()
        openImages(app)
        XCTAssertTrue(app.buttons["images.library.add"].waitForExistence(timeout:10));app.buttons["images.library.add"].tap()
        XCTAssertTrue(app.buttons["images.library.create"].waitForExistence(timeout:5));app.buttons["images.library.create"].tap()
        XCTAssertTrue(app.buttons["Custom"].waitForExistence(timeout:5));app.buttons["Custom"].tap()
        for (label,value) in [("Image name","Crop study"),("Width in pixels","400"),("Height in pixels","300")] {
            let field = app.textFields[label];XCTAssertTrue(field.waitForExistence(timeout:5));field.tap()
            if let prior = field.value as? String {field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:prior.count))}
            field.typeText(value)
        }
        app.buttons["images.create.confirm"].tap()
        let canvas = app.descendants(matching:.any)["images.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout:10))
        selectTool("paint",in:app)
        canvas.coordinate(withNormalizedOffset:CGVector(dx:0.15,dy:0.2)).press(forDuration:0.05,
            thenDragTo:canvas.coordinate(withNormalizedOffset:CGVector(dx:0.85,dy:0.8)))
        XCTAssertTrue(waitFor { app.buttons["images.undo"].isEnabled })
        selectTool("crop",in:app)
        let size = app.descendants(matching:.any)["images.crop.size"].firstMatch
        XCTAssertTrue(size.waitForExistence(timeout:5))
        XCTAssertTrue(app.sliders["images.crop.straighten"].exists || app.descendants(matching:.any)["images.crop.straighten"].exists)
        XCTAssertFalse(app.buttons["images.crop.apply"].isEnabled, "The whole canvas is nothing to apply")
        app.buttons["images.crop.aspect"].tap()
        let square = app.buttons["images.crop.aspect.1x1"]
        XCTAssertTrue(square.waitForExistence(timeout:5));square.tap()
        XCTAssertTrue(waitFor { size.label.hasPrefix("300 × 300") }, size.label)
        let shot = XCTAttachment(screenshot:app.screenshot());shot.name = "Crop frame 1:1 with toolbar";shot.lifetime = .keepAlways;add(shot)
        XCTAssertTrue(app.buttons["images.crop.apply"].isEnabled)
        // Slide the square to the right edge, then straighten about 8°: the frame stays on the canvas.
        let box = canvas.frame, y = box.midY
        app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:box.midX,dy:y)).press(forDuration:0.05,
            thenDragTo:app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:box.midX + 80,dy:y)))
        let slider = app.descendants(matching:.any)["images.crop.straighten"].firstMatch
        XCTAssertTrue(slider.exists)
        slider.coordinate(withNormalizedOffset:CGVector(dx:0.5 + 0.5 * 8 / 45,dy:0.7)).tap()
        XCTAssertTrue(waitFor { (slider.value as? String)?.hasPrefix("7") == true || (slider.value as? String)?.hasPrefix("8") == true }, "\(String(describing:slider.value))")
        XCTAssertTrue(waitFor { !size.label.hasPrefix("300 × 300") }, "Straightening shrinks the frame: \(size.label)")
        app.buttons["images.crop.apply"].tap()
        XCTAssertTrue(waitFor { !app.buttons["images.crop.apply"].isEnabled && app.buttons["images.undo"].isEnabled })
        app.buttons["images.editor.done"].tap()
    }

    /// P2: the floating canvas toolbar's Zoom ▾ presets, double tap to fit, and the selection's marching ants.
    @MainActor
    func testCanvasToolbarZoomDoubleTapAndMarchingAnts() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(en)","-AppleLocale","en_US","-launchScreen","3",
                                "-permissionWelcomeCompletedV2","YES","-imagesTestFolder",UUID().uuidString]
        app.launch()
        openImages(app)
        // A canvas big enough that 200% is within the 0.25…16 zoom range on a phone.
        XCTAssertTrue(app.buttons["images.library.add"].waitForExistence(timeout:10));app.buttons["images.library.add"].tap()
        XCTAssertTrue(app.buttons["images.library.create"].waitForExistence(timeout:5));app.buttons["images.library.create"].tap()
        XCTAssertTrue(app.buttons["Custom"].waitForExistence(timeout:5));app.buttons["Custom"].tap()
        for (label,value) in [("Image name","Toolbar study"),("Width in pixels","600"),("Height in pixels","400")] {
            let field = app.textFields[label];XCTAssertTrue(field.waitForExistence(timeout:5));field.tap()
            if let prior = field.value as? String {field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:prior.count))}
            field.typeText(value)
        }
        app.buttons["images.create.confirm"].tap()
        let canvas = app.descendants(matching:.any)["images.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout:10))
        // The bar under the canvas reads the zoom as a percentage of actual pixels, never "Fit"; with no tool open the
        // floating bar on the canvas is gone (it holds only a tool's options).
        let zoom = app.buttons["images.canvas.tool.zoom"]
        XCTAssertTrue(zoom.waitForExistence(timeout:5))
        let fitted = zoom.value as? String ?? ""
        XCTAssertTrue(fitted.hasSuffix("%"), fitted)
        XCTAssertFalse(app.descendants(matching:.any)["images.canvas.tools"].firstMatch.exists)
        // Touch and hold: the presets, and on a phone Zoom in and Zoom out.
        zoom.press(forDuration:1.5)
        XCTAssertTrue(app.buttons["images.zoom.200"].waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["images.zoom.in"].exists && app.buttons["images.zoom.out"].exists)
        app.buttons["images.zoom.200"].tap()
        XCTAssertTrue(waitFor { (zoom.value as? String) == "200%" }, "\(String(describing:zoom.value))")
        // A double tap on the document's centre fits, the blank image's Add slot there notwithstanding.
        XCTAssertTrue(app.descendants(matching:.any)["images.canvas.addSlot"].firstMatch.exists, "A new image shows the Add slot")
        canvas.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).doubleTap()
        XCTAssertTrue(waitFor { (zoom.value as? String) == fitted }, "\(String(describing:zoom.value))")
        // A tap on the percentage goes to 100%, and back to Fit.
        zoom.tap()
        XCTAssertTrue(waitFor { (zoom.value as? String) == "100%" }, "\(String(describing:zoom.value))")
        zoom.tap()
        XCTAssertTrue(waitFor { (zoom.value as? String) == fitted }, "\(String(describing:zoom.value))")
        selectTool("selection",in:app)
        XCTAssertTrue(app.buttons["images.canvas.tool.ellipse"].waitForExistence(timeout:5))
        canvas.coordinate(withNormalizedOffset:CGVector(dx:0.2,dy:0.3)).press(forDuration:0.05,
            thenDragTo:canvas.coordinate(withNormalizedOffset:CGVector(dx:0.7,dy:0.8)))
        XCTAssertTrue(app.descendants(matching:.any)["images.canvas.ants"].firstMatch.waitForExistence(timeout:5))
        let ants = XCTAttachment(screenshot:app.screenshot()); ants.name = "Select with marching ants and canvas toolbar"; ants.lifetime = .keepAlways; add(ants)
        // Brush: a stroke, then the eyedropper arms the canvas (the toolbar offers Cancel) and the next tap disarms it.
        selectTool("paint",in:app)
        XCTAssertTrue(app.descendants(matching:.any)["images.canvas.tool.brush"].firstMatch.waitForExistence(timeout:5))
        canvas.coordinate(withNormalizedOffset:CGVector(dx:0.25,dy:0.5)).press(forDuration:0.05,
            thenDragTo:canvas.coordinate(withNormalizedOffset:CGVector(dx:0.75,dy:0.5)))
        let eyedropper = app.buttons["images.eyedropper"]
        XCTAssertTrue(eyedropper.waitForExistence(timeout:5)); eyedropper.tap()
        let cancel = app.buttons["images.eyedropper.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout:5))
        let brush = XCTAttachment(screenshot:app.screenshot()); brush.name = "Brush stroke with the eyedropper armed"; brush.lifetime = .keepAlways; add(brush)
        canvas.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        XCTAssertTrue(waitFor { !cancel.exists })
        app.buttons["images.editor.done"].tap()
    }

    /// The bar under the canvas: + Add opens the one Add menu (the Layers + menu's items, Text among them).
    @MainActor
    func testAddPillOpensTheLayersAddMenu() {
        continueAfterFailure = false
        let app = launchFixture()
        let pill = app.buttons["images.bar.add"]
        XCTAssertTrue(pill.waitForExistence(timeout:10))
        pill.tap()
        for id in ["images.addImage","images.layers.add.layer","images.layers.add.text","images.layers.add.adjustment","images.layers.add.group"] {
            XCTAssertTrue(app.descendants(matching:.any)[id].firstMatch.waitForExistence(timeout:5), id)
        }
        let menu = XCTAttachment(screenshot:app.screenshot()); menu.name = "Canvas bar Add menu"; menu.lifetime = .keepAlways; add(menu)
        // Text opens the Text tool.
        app.descendants(matching:.any)["images.layers.add.text"].firstMatch.tap()
        XCTAssertTrue(waitFor { app.buttons["images.tool.text"].isSelected })
        app.buttons["images.editor.done"].tap()
    }

    /// The layer chip opens Layers (and closes it again).
    @MainActor
    func testLayerChipOpensLayers() {
        continueAfterFailure = false
        let app = launchFixture()
        let chip = app.buttons["images.bar.layer"]
        XCTAssertTrue(chip.waitForExistence(timeout:10))
        XCTAssertFalse(chip.label.isEmpty)
        chip.tap()
        XCTAssertTrue(app.descendants(matching:.any)["images.panel.layers"].firstMatch.waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["images.tool.layers"].isSelected)
        // On the phone the bar steps aside while Layers is open (the panel has its own +); it returns when Layers closes.
        XCTAssertTrue(chip.waitForNonExistence(timeout:5), "No bar while Layers is open")
        selectTool("layers", in: app)
        XCTAssertTrue(waitFor { !app.buttons["images.tool.layers"].isSelected })
        XCTAssertTrue(chip.waitForExistence(timeout:5), "The bar returns when Layers closes")
        app.buttons["images.editor.done"].tap()
    }

    /// A blank image's Add slot takes only a tap: a pinch, a double tap and a long press starting on it do what they do
    /// on the bare canvas (zoom, fit, the canvas menu); a tap opens the Add menu.
    @MainActor
    func testBlankSlotTakesOnlyATap() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(en)","-AppleLocale","en_US","-launchScreen","3",
                                "-permissionWelcomeCompletedV2","YES","-imagesTestFolder",UUID().uuidString]
        app.launch()
        openImages(app)
        XCTAssertTrue(app.buttons["images.library.add"].waitForExistence(timeout:10));app.buttons["images.library.add"].tap()
        XCTAssertTrue(app.buttons["images.library.create"].waitForExistence(timeout:5));app.buttons["images.library.create"].tap()
        XCTAssertTrue(app.buttons["images.create.confirm"].waitForExistence(timeout:5));app.buttons["images.create.confirm"].tap()
        let slot = app.descendants(matching:.any)["images.canvas.addSlot"].firstMatch
        XCTAssertTrue(slot.waitForExistence(timeout:10), "A new image shows the Add slot")
        let zoom = app.buttons["images.canvas.tool.zoom"]
        XCTAssertTrue(zoom.waitForExistence(timeout:5))
        let fitted = zoom.value as? String ?? ""
        let center = { app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:slot.frame.midX, dy:slot.frame.midY)) }
        let addItem = app.descendants(matching:.any)["images.layers.add.layer"].firstMatch
        // A pinch on the slot zooms.
        slot.pinch(withScale:1.6, velocity:1)
        XCTAssertTrue(waitFor { (zoom.value as? String) != fitted }, "A pinch on the slot zooms")
        XCTAssertFalse(addItem.exists, "A pinch opens no menu")
        // A double tap on it fits.
        center().doubleTap()
        XCTAssertTrue(waitFor { (zoom.value as? String) == fitted }, "\(String(describing:zoom.value))")
        XCTAssertFalse(addItem.exists, "A double tap opens no Add menu")
        // A long press on it opens the canvas menu.
        center().press(forDuration:1.2)
        XCTAssertTrue(app.descendants(matching:.any)["images.menu.duplicate"].firstMatch.waitForExistence(timeout:5), "The canvas menu")
        XCTAssertFalse(addItem.exists)
        app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.08)).tap()
        XCTAssertTrue(waitFor { !app.descendants(matching:.any)["images.menu.duplicate"].firstMatch.exists })
        // A tap on it opens the Add menu.
        center().tap()
        XCTAssertTrue(addItem.waitForExistence(timeout:5), "A tap on the slot opens the Add menu")
        XCTAssertTrue(app.descendants(matching:.any)["images.layers.add.text"].firstMatch.exists)
        let shot = XCTAttachment(screenshot:app.screenshot()); shot.name = "Blank slot Add menu"; shot.lifetime = .keepAlways; add(shot)
        addItem.tap()
        XCTAssertTrue(waitFor { app.buttons["images.undo"].isEnabled }, "Empty layer added")
        app.buttons["images.editor.done"].tap()
    }

    @MainActor
    private func launchFixture() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(en)","-AppleLocale","en_US","-launchScreen","3",
                                "-permissionWelcomeCompletedV2","YES","-imagesTestFolder",UUID().uuidString,"-imagesTestFixture"]
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout:15)); project.tap()
        XCTAssertTrue(app.descendants(matching:.any)["images.canvas"].firstMatch.waitForExistence(timeout:10))
        return app
    }

    /// P2: a long press on the canvas opens the layer menu (Arrange ▸ and Duplicate among it); a command form previews
    /// its settings on the canvas live before Apply.
    @MainActor
    func testCanvasContextMenuShowsArrange() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(en)","-AppleLocale","en_US","-launchScreen","3",
                                "-permissionWelcomeCompletedV2","YES","-imagesTestFolder",UUID().uuidString,"-imagesTestFixture"]
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout:15)); project.tap()
        let canvas = app.descendants(matching:.any)["images.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout:10))
        let undo = app.buttons["images.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout:5))
        let undoable = undo.isEnabled
        canvas.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).press(forDuration:1.2)
        let duplicate = app.descendants(matching:.any)["images.menu.duplicate"].firstMatch
        XCTAssertTrue(duplicate.waitForExistence(timeout:5), "The canvas menu lists Duplicate")
        let arrange = app.descendants(matching:.any)["images.menu.arrange"].firstMatch
        XCTAssertTrue(arrange.exists, "The canvas menu lists Arrange")
        for id in ["images.menu.cut","images.menu.copy","images.menu.paste","images.menu.delete"] {
            XCTAssertTrue(app.descendants(matching:.any)[id].firstMatch.exists, id)
        }
        let menu = XCTAttachment(screenshot:app.screenshot()); menu.name = "Canvas context menu"; menu.lifetime = .keepAlways; add(menu)
        arrange.tap()
        XCTAssertTrue(app.descendants(matching:.any)["images.menu.bringToFront"].firstMatch.waitForExistence(timeout:5))
        let submenu = XCTAttachment(screenshot:app.screenshot()); submenu.name = "Canvas context menu Arrange"; submenu.lifetime = .keepAlways; add(submenu)
        // Dismiss without running anything: nothing was edited. Above the menu, which opens under the press and (since
        // P4's Ask Senko section) reaches far down the screen.
        app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.25)).tap()
        XCTAssertTrue(waitFor { !app.descendants(matching:.any)["images.menu.bringToFront"].firstMatch.exists })
        XCTAssertEqual(undo.isEnabled, undoable, "Opening the menu edits nothing")
        // Hue/Saturation with Preview on: the canvas shows the moved slider before Apply.
        selectTool("commands",in:app)
        let search = app.textFields["images.tools.search"]
        XCTAssertTrue(search.waitForExistence(timeout:5)); search.tap(); search.typeText("hue")
        let hue = app.buttons["images.command.image.adjustments.hueSaturation"]
        XCTAssertTrue(hue.waitForExistence(timeout:5)); hue.tap()
        let preview = app.switches["images.panel.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout:5))
        XCTAssertEqual(preview.value as? String, "1", "Preview starts on")
        XCTAssertTrue(waitFor { !app.keyboards.firstMatch.exists }, "The search keyboard goes away with the form open")
        let slider = app.sliders["images.panel.param.hue"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout:5)); slider.adjust(toNormalizedSliderPosition:0.85)
        RunLoop.current.run(until:Date().addingTimeInterval(1.5))
        let live = XCTAttachment(screenshot:app.screenshot()); live.name = "Hue/Saturation live preview"; live.lifetime = .keepAlways; add(live)
        XCTAssertEqual(undo.isEnabled, undoable, "A preview is not an edit")
        app.buttons["studio.panel.cancel"].tap()
        XCTAssertTrue(waitFor { !preview.exists })
        XCTAssertEqual(undo.isEnabled, undoable)
        app.buttons["images.editor.done"].tap()
    }

    /// A command's settings in the panel: the field being typed in is between the panel's header and the keyboard, what
    /// Apply refuses is said in view, and Cancel is back on More's list with its search. A stand-in takes the keyboard's
    /// place on the phone, as in `testTabletopPutsCanvasAboveCrease`.
    @MainActor
    func testCommandSettingsTypeAboveTheKeyboard() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(en)","-AppleLocale","en_US","-launchScreen","3",
                                "-permissionWelcomeCompletedV2","YES","-imagesTestFolder",UUID().uuidString,"-imagesTestFixture"]
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        if phone { app.launchArguments += ["-imagesDebugKeyboardHeight","300"] }
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout:15)); project.tap()
        selectTool("commands",in:app)
        let search = app.textFields["images.tools.search"]
        XCTAssertTrue(search.waitForExistence(timeout:5)); search.tap(); search.typeText("canvas size")
        let command = app.buttons["images.command.image.canvasSize"]
        XCTAssertTrue(command.waitForExistence(timeout:5)); command.tap()
        let apply = app.buttons["studio.panel.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout:5))
        for name in ["width","height"] {
            let field = app.textFields["images.panel.param.\(name)"]
            XCTAssertTrue(field.waitForExistence(timeout:5), name); field.tap(); field.typeText("1x")
            let keyboard = phone ? app.otherElements["images.debug.keyboard"] : app.keyboards.firstMatch
            XCTAssertTrue(keyboard.waitForExistence(timeout:5), name)
            XCTAssertTrue(waitFor { field.frame.maxY <= keyboard.frame.minY && field.frame.minY >= apply.frame.maxY },
                          "\(name): \(field.frame) between \(apply.frame) and \(keyboard.frame)")
            XCTAssertTrue(field.isHittable, name)
        }
        let undo = app.buttons["images.undo"], undoable = undo.isEnabled
        apply.tap()
        let message = app.staticTexts["Enter a number for Width."]
        XCTAssertTrue(message.waitForExistence(timeout:5))
        XCTAssertTrue(waitFor { message.isHittable }, "What is wrong is in view")
        XCTAssertEqual(app.alerts.count, 0, "and said once")
        XCTAssertEqual(undo.isEnabled, undoable)
        app.buttons["studio.panel.cancel"].tap()
        XCTAssertTrue(command.waitForExistence(timeout:5), "More's list again")
        XCTAssertEqual(search.value as? String, "canvas size")
        app.buttons["images.editor.done"].tap()
    }

    @MainActor
    private func waitFor(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    @MainActor
    func testChannelViewAndQuickMaskSelectionInNativeEditor() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(en)","-AppleLocale","en_US","-launchScreen","3",
                                "-permissionWelcomeCompletedV2","YES","-imagesTestFolder",UUID().uuidString,"-imagesTestFixture"]
        app.launch()
        openImages(app)
        XCTAssertTrue(app.buttons["images.project.UI Test Image"].waitForExistence(timeout:10)); app.buttons["images.project.UI Test Image"].tap()
        selectTool("channels",in:app)
        tapInspector("Red",in:app)
        XCTAssertTrue(app.staticTexts["Editing Red channel"].waitForExistence(timeout:5))
        let red = XCTAttachment(screenshot:app.screenshot()); red.name = "Native red channel display"; red.lifetime = .keepAlways; add(red)
        tapInspector("RGB",in:app)
        selectTool("selection",in:app)
        let canvas = app.descendants(matching:.any)["images.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout:5))
        canvas.coordinate(withNormalizedOffset:CGVector(dx:0.2,dy:0.5)).press(forDuration:0.05,
            thenDragTo:canvas.coordinate(withNormalizedOffset:CGVector(dx:0.4,dy:0.5)))
        selectTool("channels",in:app)
        tapInspector("Quick Mask",in:app)
        XCTAssertTrue(app.staticTexts["Editing Quick Mask"].waitForExistence(timeout:5))
        let mask = XCTAttachment(screenshot:app.screenshot()); mask.name = "Quick Mask selection overlay"; mask.lifetime = .keepAlways; add(mask)
        app.buttons["Finish selection"].firstMatch.tap()
        XCTAssertFalse(app.staticTexts["Editing Quick Mask"].exists)
        app.buttons["images.editor.done"].tap()
    }

    @MainActor
    func testMaskViewsAndSmartContentsReturnInNativeEditor() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(en)","-AppleLocale","en_US","-launchScreen","3",
                                "-permissionWelcomeCompletedV2","YES","-imagesTestFolder",UUID().uuidString,"-imagesTestFixture"]
        app.launch()
        openImages(app)
        XCTAssertTrue(app.buttons["images.project.UI Test Image"].waitForExistence(timeout:10)); app.buttons["images.project.UI Test Image"].tap()
        selectTool("layers",in:app)
        tapInspector("Add mask",in:app)
        tapInspector("Mask",in:app)
        let mask = XCTAttachment(screenshot:app.screenshot())
        mask.name = "Layer mask grayscale view in native editor"; mask.lifetime = .keepAlways; add(mask)
        tapInspector("Image",in:app)
        tapInspector("Convert to Smart Object",in:app)
        tapInspector("Edit contents",in:app)
        XCTAssertTrue(app.buttons["images.contents.back"].waitForExistence(timeout:10))
        let contents = XCTAttachment(screenshot:app.screenshot())
        contents.name = "Smart Object contents with Back to image"; contents.lifetime = .keepAlways; add(contents)
        app.buttons["images.contents.back"].tap()
        XCTAssertFalse(app.buttons["images.contents.back"].exists)
        app.buttons["images.editor.done"].tap()
        XCTAssertTrue(app.buttons["images.library.add"].waitForExistence(timeout:10))
    }

    /// Final review (carried): the Mask view chips (Image / Mask / Overlay) keep each label on one line, in English and
    /// German, on the iPad's Move inspector (Properties) and the phone's Layers panel: every chip is a whole 44pt target,
    /// side by side in one row. Unit twin: ImagesLayersTests.testMaskViewChipLabelsNeverBreakMidWord.
    @MainActor func testMaskViewChipsEnglish() throws { try maskViewChips("en", "en_US", labels: ["Image", "Mask", "Overlay"]) }
    @MainActor func testMaskViewChipsGerman() throws { try maskViewChips("de", "de_DE", labels: ["Bild", "Maske", "Überlagern"]) }

    @MainActor
    private func maskViewChips(_ language: String, _ locale: String, labels: [String]) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", locale, "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture"]
        app.launch()
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30)); production.tap()
        let kind = app.descendants(matching: .any).matching(identifier: "production.kind").firstMatch.buttons.element(boundBy: 1)
        XCTAssertTrue(kind.waitForExistence(timeout: 10)); kind.tap()
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        let pad = app.buttons["images.panel.tab.properties"].waitForExistence(timeout: 5)
        if !pad { selectTool("layers", in: app) }
        let addMask = app.buttons["images.layers.mask"]
        XCTAssertTrue(addMask.waitForExistence(timeout: 10)); addMask.tap()
        if pad { selectTool("move", in: app) }
        let ids = ["off", "gray", "overlay"].map { app.buttons["images.maskView.\($0)"] }
        XCTAssertTrue(ids[0].waitForExistence(timeout: 10))
        if !ids[2].isHittable { inspector(in: app).swipeUp() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        for (chip, label) in zip(ids, labels) {
            XCTAssertTrue(chip.exists, label)
            XCTAssertEqual(chip.label, label)
            XCTAssertGreaterThanOrEqual(chip.frame.height, 43.5, label)
            XCTAssertEqual(chip.frame.minY, ids[0].frame.minY, accuracy: 1, "\(label) in the same row")
        }
        XCTAssertLessThan(ids[0].frame.maxX, ids[1].frame.minX)
        XCTAssertLessThan(ids[1].frame.maxX, ids[2].frame.minX)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "mask-view-chips-\(pad ? "ipad" : "phone")-\(language)"; shot.lifetime = .keepAlways; add(shot)
    }

    /// Layers › + › Empty layer ("Add layer" to VoiceOver).
    @MainActor
    private func addLayer(in app: XCUIApplication) {
        let add = app.buttons["images.layers.add"]
        XCTAssertTrue(add.waitForExistence(timeout:5)); add.tap()
        let item = app.buttons["Add layer"].firstMatch.exists ? app.buttons["Add layer"].firstMatch : app.buttons["Empty layer"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout:5)); item.tap()
        XCTAssertTrue(waitFor { !item.exists })
    }

    @MainActor
    private func layerRow(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'images.layers.row.' AND label == %@", name)).firstMatch
    }

    /// P3 Layers: add a layer, rename it inline, drag it above another by its handle, group it, hide it.
    @MainActor
    func testLayersPanelRenameReorderAndGroup() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(en)","-AppleLocale","en_US","-launchScreen","3",
                                "-permissionWelcomeCompletedV2","YES","-imagesTestFolder",UUID().uuidString]
        app.launch()
        openImages(app)
        XCTAssertTrue(app.buttons["images.library.add"].waitForExistence(timeout:10));app.buttons["images.library.add"].tap()
        XCTAssertTrue(app.buttons["images.library.create"].waitForExistence(timeout:5));app.buttons["images.library.create"].tap()
        XCTAssertTrue(app.buttons["Custom"].waitForExistence(timeout:5));app.buttons["Custom"].tap()
        for (label,value) in [("Image name","Layers study"),("Width in pixels","400"),("Height in pixels","300")] {
            let field = app.textFields[label];XCTAssertTrue(field.waitForExistence(timeout:5));field.tap()
            if let prior = field.value as? String {field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:prior.count))}
            field.typeText(value)
        }
        app.buttons["images.create.confirm"].tap()
        let canvas = app.descendants(matching:.any)["images.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout:10))
        let rows = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'images.layers.row.'"))
        // Two painted layers: the first (renamed Sky) under the second.
        for y in [0.35, 0.65] {
            selectTool("layers",in:app)
            let before = rows.element(boundBy:0).waitForExistence(timeout:5) ? rows.element(boundBy:0).identifier : ""
            addLayer(in:app)
            // The new layer lands on top, selected (the list is lazy: only rows on screen exist).
            XCTAssertTrue(waitFor { rows.element(boundBy:0).identifier != before && rows.element(boundBy:0).isSelected },
                          "Add layer adds a selected row on top")
            if y == 0.35 {
                let added = rows.element(boundBy:0)
                let name = added.label
                tapInspector(name,in:app)
                let field = app.textFields["images.layers.rename"]
                XCTAssertTrue(field.waitForExistence(timeout:5), "A tap on the selected row's name renames it")
                field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:name.count + 2) + "  Sky \n")
                XCTAssertTrue(layerRow("Sky",in:app).waitForExistence(timeout:5), "Return commits the trimmed name")
                XCTAssertFalse(field.exists)
            }
            selectTool("paint",in:app)
            canvas.coordinate(withNormalizedOffset:CGVector(dx:0.2,dy:y)).press(forDuration:0.05,
                thenDragTo:canvas.coordinate(withNormalizedOffset:CGVector(dx:0.8,dy:y)))
            XCTAssertTrue(waitFor { app.buttons["images.undo"].isEnabled })
        }
        selectTool("layers",in:app)
        let sky = layerRow("Sky",in:app), strip = inspector(in: app)
        XCTAssertTrue(strip.waitForExistence(timeout:5))
        let top = rows.element(boundBy:0)
        // Scroll the rows into view (the list is lazy; a tap on the selected top row would rename it).
        let last = rows.element(boundBy:2)
        func shown() -> Bool { [top, sky, last].allSatisfy { $0.exists && strip.frame.contains($0.frame) } }
        for _ in 0..<8 where !shown() {
            strip.coordinate(withNormalizedOffset:CGVector(dx:0.02,dy:0.8)).press(forDuration:0.05,
                thenDragTo:strip.coordinate(withNormalizedOffset:CGVector(dx:0.02,dy:0.6)), withVelocity:100, thenHoldForDuration:0.1)
        }
        XCTAssertTrue(shown(), "The three rows fit the Layers panel")
        XCTAssertNotEqual(top.label, "Sky")
        let topName = top.label
        XCTAssertTrue(sky.frame.minY > top.frame.minY)
        let origin = app.coordinate(withNormalizedOffset:.zero)
        let handleX = strip.frame.maxX - 16 - 4 - 22
        // Drag Sky down by its handle (the row's trailing 44 pt) onto the lower half of the bottom row.
        let bottom = last
        let bottomName = bottom.label
        origin.withOffset(CGVector(dx:handleX, dy:sky.frame.midY)).press(forDuration:0.1,
            thenDragTo:origin.withOffset(CGVector(dx:handleX, dy:bottom.frame.maxY - 6)), withVelocity:120, thenHoldForDuration:0.3)
        XCTAssertTrue(waitFor { rows.element(boundBy:2).label == "Sky" }, "Sky moved below \(bottomName)")
        XCTAssertEqual(rows.element(boundBy:1).label, bottomName)
        // Then up onto the top half of the top row.
        origin.withOffset(CGVector(dx:handleX, dy:sky.frame.midY)).press(forDuration:0.1,
            thenDragTo:origin.withOffset(CGVector(dx:handleX, dy:top.frame.minY + 6)), withVelocity:120, thenHoldForDuration:0.3)
        XCTAssertTrue(waitFor { rows.element(boundBy:0).label == "Sky" }, "Sky moved above \(topName)")
        // Group it (the moved layer is the selected one).
        tapInspector("Group",in:app)
        let group = rows.element(boundBy:0)
        if !waitFor({ rows.element(boundBy:0).label.hasPrefix("Group") }) {
            let tree = XCTAttachment(string:app.debugDescription); tree.name = "tree"; tree.lifetime = .keepAlways; add(tree)
            let shot = XCTAttachment(screenshot:app.screenshot()); shot.name = "group failure"; shot.lifetime = .keepAlways; add(shot)
            XCTFail("Group wraps Sky: \(rows.element(boundBy:0).label)")
        }
        XCTAssertTrue(waitFor { layerRow("Sky",in:app).frame.minX > group.frame.minX + 8 }, "Sky indents under its group")
        // Hide it, then show it again.
        tapInspector("Hide Sky",in:app)
        XCTAssertTrue(app.buttons["Show Sky"].waitForExistence(timeout:5))
        tapInspector("Show Sky",in:app)
        XCTAssertTrue(app.buttons["Hide Sky"].waitForExistence(timeout:5))
        // The + menu over the rows (group, thumbnails) for the record.
        tapInspector("Add",in:app)
        XCTAssertTrue(app.buttons["Add group"].firstMatch.waitForExistence(timeout:5) || app.buttons["Group"].firstMatch.exists)
        let menu = XCTAttachment(screenshot:app.screenshot()); menu.name = "Layers panel with group, thumbnails and Add menu"
        menu.lifetime = .keepAlways; add(menu)
        app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.15)).tap()
        app.buttons["images.editor.done"].tap()
    }

    /// Home › Production › Images (Images moved into Production with Videos and Terminal).
    @MainActor
    private func openImages(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30), file: file, line: line); production.tap()
        let images = app.descendants(matching: .any).matching(identifier: "production.kind").firstMatch.buttons["Photos"]
        XCTAssertTrue(images.waitForExistence(timeout: 10), file: file, line: line); images.tap()
    }

    /// The open tool's panel: the shell's, whose id ends with the tool, or the inspector's properties in a wide window.
    @MainActor
    private func panel(in app: XCUIApplication) -> XCUIElement {
        let wide = app.scrollViews["images.inspector"]
        if wide.exists { return wide }
        return app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'images.inspector.' AND identifier != 'images.inspector.none'")).firstMatch
    }

    /// What scrolls in `panel`.
    @MainActor
    private func inspector(in app: XCUIApplication) -> XCUIElement {
        let wide = app.scrollViews["images.inspector"]
        return wide.exists ? wide : panel(in: app).scrollViews.firstMatch
    }

    /// The bar's title opens the Project menu.
    @MainActor
    private func openProjectMenu(_ app: XCUIApplication, line: UInt = #line) {
        let title = app.buttons["images.editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), line: line); title.tap()
        XCTAssertTrue(app.textFields["images.project.name"].waitForExistence(timeout: 5), "The Project menu opens", line: line)
    }

    @MainActor
    private func closeProjectMenu(_ app: XCUIApplication, line: UInt = #line) {
        let close = app.buttons["images.project.close"]
        // Wide: a popover, which a tap outside closes.
        if close.exists { close.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)).tap() }
        XCTAssertTrue(app.textFields["images.project.name"].waitForNonExistence(timeout: 5), line: line)
    }

    /// Opens the Project menu and taps the row or tile `id`, which closes it.
    @MainActor
    private func chooseFromProjectMenu(_ id: String, in app: XCUIApplication, line: UInt = #line) {
        openProjectMenu(app, line: line)
        let row = app.buttons[id]
        XCTAssertTrue(row.waitForExistence(timeout: 5), id, line: line)
        for _ in 0..<4 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        XCTAssertTrue(app.textFields["images.project.name"].waitForNonExistence(timeout: 5), line: line)
    }

    /// The canvas speaks the image's size.
    @MainActor
    private func assertImageSize(_ width: Int, _ height: Int, in app: XCUIApplication, line: UInt = #line) {
        let canvas = app.descendants(matching: .any)["images.canvas"].firstMatch
        XCTAssertTrue(waitFor(timeout: 10) { canvas.exists && canvas.value as? String == "\(width) by \(height) pixels" },
                      canvas.exists ? canvas.value as? String ?? "" : "no canvas", line: line)
    }

    @MainActor
    private func tapInspector(_ label: String,in app: XCUIApplication) {
        let strip = inspector(in: app), button = strip.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout:10))
        for _ in 0..<8 {
            if strip.frame.insetBy(dx:0,dy:4).contains(button.frame) {break}
            let forward = button.frame.midY > strip.frame.midY
            let distance = min(abs(button.frame.midY-strip.frame.midY),strip.frame.height*0.65)/strip.frame.height
            let y = forward ? 0.85 : 0.15
            // In the panel's side margin, clear of controls: a press on a full-width slider drags the slider instead.
            strip.coordinate(withNormalizedOffset:CGVector(dx:0.02,dy:y)).press(forDuration:0.05,
                thenDragTo:strip.coordinate(withNormalizedOffset:CGVector(dx:0.02,dy:y+(forward ? -distance : distance))),
                withVelocity:100,thenHoldForDuration:0.1)
        }
        XCTAssertTrue(strip.frame.contains(button.frame),"Scroll to \(label) before tapping")
        button.tap()
    }

    @MainActor
    func testSavedCurvesLayerReopensWithItsEditedControlPoint() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(en)","-AppleLocale","en_US","-launchScreen","3",
                                "-permissionWelcomeCompletedV2","YES","-imagesTestFolder",UUID().uuidString,"-imagesTestFixture"]
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout:15)); project.tap()
        selectTool("commands",in:app)
        let search = app.textFields["images.tools.search"]
        XCTAssertTrue(search.waitForExistence(timeout:5)); search.tap(); search.typeText("curves")
        let create = app.buttons["images.command.layer.newAdjustmentLayer.curves"]
        XCTAssertTrue(create.waitForExistence(timeout:5)); create.tap()
        XCTAssertTrue(app.buttons["Add point"].waitForExistence(timeout:5)); app.buttons["Add point"].tap()
        let output = app.sliders["Output"]
        XCTAssertTrue(output.waitForExistence(timeout:5))
        let identity = output.value as? String
        output.adjust(toNormalizedSliderPosition:0.7)
        let edited = output.value as? String
        XCTAssertNotNil(edited); XCTAssertNotEqual(identity,edited)
        app.buttons["Apply"].tap()
        app.buttons["images.editor.done"].tap()
        XCTAssertTrue(project.waitForExistence(timeout:10))
        app.terminate()
        app.launchArguments.removeAll { $0 == "-imagesTestFixture" }
        app.launch()
        openImages(app)
        XCTAssertTrue(project.waitForExistence(timeout:10)); project.tap()
        selectTool("layers",in:app)
        let edit = app.buttons["images.layer.adjustment"]
        let inspector = self.inspector(in: app)
        XCTAssertTrue(edit.waitForExistence(timeout:5))
        if !inspector.frame.contains(edit.frame) { inspector.swipeUp() }
        edit.tap()
        let point = app.buttons["images.tone.point"]
        XCTAssertTrue(point.waitForExistence(timeout:5)); point.tap()
        let middle = app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@","127 →")).firstMatch
        XCTAssertTrue(middle.waitForExistence(timeout:5)); middle.tap()
        guard let before = Double(edited ?? ""),let after = Double(output.value as? String ?? "") else {
            return XCTFail("The Output slider must expose its numeric value")
        }
        // PhotoCraft's editable parameter representation rounds curve values
        // to a tenth of a channel level when it reopens the native adjustment.
        XCTAssertEqual(after,before,accuracy:0.1,"Reopening must retain the edited curve, rather than start at defaults")
        let evidence = XCTAttachment(screenshot:app.screenshot())
        evidence.name = "Saved Curves adjustment layer reopened"
        evidence.lifetime = .keepAlways
        add(evidence)
        app.buttons["Cancel"].tap()
        app.buttons["images.editor.done"].tap()
    }

    @MainActor
    private func selectTool(_ name: String, in app: XCUIApplication) {
        let tool = app.buttons["images.tool.\(name)"]
        XCTAssertTrue(tool.waitForExistence(timeout:10))
        let strip = app.descendants(matching: .any)["images.tools"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout:5))
        for _ in 0..<6 {
            // Move toward the target without flinging past it; its frame also avoids
            // iOS 27's off-screen SwiftUI isHittable resolver exception.
            // (The strip's own margin is 8, where its first and last tiles end.)
            if strip.frame.insetBy(dx:4,dy:0).contains(tool.frame) {break}
            let forward = tool.frame.midX > strip.frame.midX
            let distance = min(abs(tool.frame.midX-strip.frame.midX),strip.frame.width*0.65)/strip.frame.width
            let x = forward ? 0.85 : 0.15
            let endX = x+(forward ? -distance : distance)
            strip.coordinate(withNormalizedOffset:CGVector(dx:x,dy:0.4)).press(forDuration:0.05,
                thenDragTo:strip.coordinate(withNormalizedOffset:CGVector(dx:endX,dy:0.4)),withVelocity:100,thenHoldForDuration:0.1)
        }
        XCTAssertTrue(strip.frame.contains(tool.frame),"Scroll to the \(name) tool before tapping it: \(tool.frame) in \(strip.frame)")
        tool.tap()
    }

    /// Adjust opens on its dials; Invert and the command list sit behind "All adjustments" (the panel's own row).
    @MainActor
    private func openAllAdjustments(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let all = app.buttons["images.adjust.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 10), file: file, line: line)
        if !all.isHittable { inspector(in: app).swipeLeft() }
        all.tap()
        XCTAssertTrue(app.buttons["images.operation.invert"].waitForExistence(timeout: 5), file: file, line: line)
    }

    /// Fix round 1: on a phone in portrait at the default text size, Adjust leaves the canvas at least 240 pt; its panel
    /// shows Dials or Looks (the header's toggle), never both, at one height, so the canvas does not jump.
    @MainActor
    func testPhoneAdjustKeepsTheCanvas() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture",
                                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launch()
        XCUIDevice.shared.orientation = .portrait
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        let tool = app.buttons["images.tool.adjustments"]
        XCTAssertTrue(tool.waitForExistence(timeout: 10))
        if app.buttons["images.panel.tab.properties"].exists { throw XCTSkip("a phone test") }
        tool.tap()
        let ruler = app.descendants(matching: .any)["images.adjust.slider"].firstMatch
        XCTAssertTrue(ruler.waitForExistence(timeout: 10), "Adjust opens on its Dials page")
        let canvas = app.descendants(matching: .any)["images.canvas"].firstMatch
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let dialsHeight = canvas.frame.height
        XCTAssertGreaterThanOrEqual(dialsHeight, 240, "canvas \(dialsHeight) with Adjust open")
        let warm = app.buttons["images.adjust.look.warm"]
        XCTAssertFalse(warm.isHittable, "No looks row under the dials")
        // A toggle (XCUITest may list it as a switch): its value says whether the Looks page shows.
        let looks = app.descendants(matching: .any)["images.adjust.looks"].firstMatch
        XCTAssertTrue(looks.exists); let off = looks.value as? String
        looks.tap()
        XCTAssertTrue(waitFor { warm.isHittable }, "The Looks page")
        XCTAssertNotEqual(looks.value as? String, off, "The toggle's spoken value follows the page")
        XCTAssertFalse(ruler.isHittable, "The dials wait on their own page")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(canvas.frame.height, dialsHeight, accuracy: 1, "The canvas does not jump")
        warm.tap()
        XCTAssertTrue(waitFor { app.buttons["images.adjust.done"].isEnabled })
        XCTAssertTrue(warm.isHittable, "Choosing a look stays on the Looks page")
        looks.tap()
        XCTAssertTrue(waitFor { ruler.isHittable }, "Back to the dials")
        XCTAssertGreaterThanOrEqual(canvas.frame.height, 240)
    }

    /// Task 6 (forced wide): a dial moved and Apply make one History step "Adjust", and one Undo takes it away.
    @MainActor
    func testAdjustDialCommitsOneStep() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture",
                                "-imagesDebugWideMinWidth", "300"]
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        let tool = app.buttons["images.tool.adjustments"]
        XCTAssertTrue(tool.waitForExistence(timeout: 10)); tool.tap()
        let exposure = app.descendants(matching: .any)["images.adjust.dial.exposure"].firstMatch
        XCTAssertTrue(exposure.waitForExistence(timeout: 10), "Adjust opens on its dials")
        let done = app.buttons["images.adjust.done"], reset = app.buttons["images.adjust.reset"], undo = app.buttons["images.undo"]
        XCTAssertTrue(done.exists && reset.exists)
        XCTAssertFalse(done.isEnabled, "Nothing pending: Apply is off"); XCTAssertFalse(reset.isEnabled)
        XCTAssertFalse(undo.isEnabled)
        XCTAssertEqual(done.label, "Apply")
        for id in ["images.adjust.look.none", "images.adjust.look.warm", "images.adjust.look.cool", "images.adjust.look.mono",
                   "images.adjust.allEffects", "images.adjust.all"] {
            XCTAssertTrue(app.buttons[id].exists, id)
        }
        // The dial's drawn slider takes a drag (XCUITest's slider adjust needs a UIKit slider's scrubber attributes).
        exposure.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05,
            thenDragTo: exposure.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)), withVelocity: 300, thenHoldForDuration: 0.1)
        XCTAssertTrue(waitFor { done.isEnabled }, "A moved dial is pending")
        XCTAssertTrue(undo.isEnabled, "Undo clears pending values")
        XCTAssertNotEqual(exposure.value as? String, "0")
        XCTAssertTrue(app.buttons["images.redo"].exists && !app.buttons["images.redo"].isEnabled)
        done.tap()
        XCTAssertTrue(waitFor { !done.isEnabled }, "Applied: back to neutral")
        XCTAssertEqual(exposure.value as? String, "0")
        app.buttons["images.panel.tab.history"].tap()
        let top = app.descendants(matching: .any)["images.history.row.1"].firstMatch
        XCTAssertTrue(top.waitForExistence(timeout: 5))
        XCTAssertEqual(top.label, "Adjust")
        XCTAssertFalse(app.descendants(matching: .any)["images.history.row.2"].firstMatch.exists, "One step")
        undo.tap()
        XCTAssertTrue(waitFor { !undo.isEnabled }, "One Undo takes the adjustment away")
    }

    /// Task 6: on a type layer the panel says why and keeps only "All adjustments" (no dead dials).
    @MainActor
    func testAdjustDisabledOnTextLayer() {
        continueAfterFailure = false
        let app = launchFixture()
        // The 2 × 1 fixture has no room for type: 400 px wide first (the height follows).
        chooseFromProjectMenu("images.menu.imageSize", in: app)
        let width = app.textFields["images.imageSize.width"]
        XCTAssertTrue(width.waitForExistence(timeout: 5)); width.tap()
        if let prior = width.value as? String { width.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: prior.count)) }
        width.typeText("400")
        app.buttons["images.imageSize.apply"].tap()
        XCTAssertTrue(waitFor { app.buttons["images.undo"].isEnabled }, "Resized")
        let pill = app.buttons["images.bar.add"]
        XCTAssertTrue(pill.waitForExistence(timeout: 10)); pill.tap()
        let text = app.descendants(matching: .any)["images.layers.add.text"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5)); text.tap()
        // The Text tool's field grows over lines: a text view (a text field on older systems).
        let apply = app.buttons["images.text.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 5))
        let view = app.textViews["Your text"], plain = app.textFields["Your text"]
        let field = view.waitForExistence(timeout: 3) ? view : plain
        XCTAssertTrue(field.exists, "The Text tool's field")
        field.tap(); field.typeText("Hi")
        apply.tap()
        XCTAssertTrue(app.staticTexts["Edit text"].waitForExistence(timeout: 10), "The type layer was added and is active")
        // Put Text away (and its keyboard) so the tool strip is in reach.
        app.buttons["studio.panel.close"].tap()
        XCTAssertTrue(waitFor { !app.keyboards.firstMatch.exists })
        selectTool("adjustments", in: app)
        let line = app.descendants(matching: .any)["images.adjust.ineligible"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["images.adjust.all"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["images.adjust.dial.exposure"].firstMatch.exists, "No dead dials")
        XCTAssertFalse(app.buttons["images.adjust.done"].exists)
        app.buttons["images.adjust.all"].tap()
        XCTAssertTrue(app.buttons["images.operation.invert"].waitForExistence(timeout: 5))
        app.buttons["images.editor.done"].tap()
    }

    @MainActor
    func testEditorHeaderShareRenameAndImageSize() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let folder = UUID().uuidString
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", folder, "-imagesTestFixture"]
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        assertHeaderFits(app, done: "Close")
        // The Project menu's name field renames the image; the bar's title follows.
        openProjectMenu(app)
        let name = app.textFields["images.project.name"]
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: ((name.value as? String)?.count ?? 0) + 2) + "Harbour\n")
        closeProjectMenu(app)
        XCTAssertTrue(waitFor { app.buttons["images.editor.title"].label.contains("Harbour") }, app.buttons["images.editor.title"].label)
        chooseFromProjectMenu("images.menu.imageSize", in: app)
        let width = app.textFields["images.imageSize.width"]
        XCTAssertTrue(width.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["images.imageSize.apply"].isEnabled)
        width.tap()
        width.doubleTap() // selects the whole number, so the next keystroke replaces it
        width.typeText("0")
        XCTAssertFalse(app.buttons["images.imageSize.apply"].isEnabled)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Image Size invalid"; shot.lifetime = .keepAlways; add(shot)
    }

    /// Every control of the bar is on screen, hittable and a real 44pt target at this width, none over another, and Close
    /// (`done`: its localized name) has no words. On the folded Duo the buttons are in the side rail and the bar is the
    /// title's; elsewhere they follow the title in the bar. The frames go in the screenshot's name.
    @MainActor
    private func assertHeaderFits(_ app: XCUIApplication, done label: String, width: CGFloat? = nil, line: UInt = #line) {
        let title = app.buttons["images.editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), line: line)
        XCTAssertTrue(title.isHittable, line: line)
        let windowWidth = app.windows.firstMatch.frame.width
        let headerWidth = width ?? windowWidth
        let left = (windowWidth - headerWidth) / 2
        let ids = ["images.undo", "images.redo", "images.ask"]
        let rail = app.buttons["images.undo"].frame.maxX < title.frame.minX || app.buttons["images.undo"].frame.minY > title.frame.maxY
        var report = "width=\(headerWidth) title=\(title.frame.minX.rounded())..\(title.frame.maxX.rounded())"
        var previous = title.frame
        for id in ids {
            let item = app.buttons[id]
            XCTAssertTrue(item.exists, id, line: line)
            XCTAssertTrue(item.isHittable, "\(id) not hittable at \(headerWidth)", line: line)
            XCTAssertGreaterThanOrEqual(item.frame.width, 43.5, "\(id) width at \(headerWidth)", line: line)
            XCTAssertGreaterThanOrEqual(item.frame.height, 36, "\(id) height at \(headerWidth)", line: line)
            XCTAssertFalse(item.frame.insetBy(dx: 0.5, dy: 0.5).intersects(previous), "\(id) overlaps what is before it", line: line)
            if !rail {
                XCTAssertLessThanOrEqual(item.frame.maxX, left + headerWidth, "\(id) off screen at \(headerWidth)", line: line)
                XCTAssertGreaterThanOrEqual(item.frame.minX, previous.maxX - 0.5, "\(id) comes after the previous item", line: line)
            }
            previous = item.frame
            report += " \(id)=\(item.frame.minX.rounded())..\(item.frame.maxX.rounded())"
        }
        let done = app.buttons["images.editor.done"]
        XCTAssertTrue(done.isHittable, "Close not hittable at \(headerWidth)", line: line)
        XCTAssertEqual(done.label, label, line: line)
        XCTAssertEqual(done.staticTexts.count, 0, line: line)
        XCTAssertLessThanOrEqual(done.frame.width, done.frame.height + 1, "Close has no extra horizontal padding", line: line)
        for id in ids + ["images.editor.title"] {
            XCTAssertFalse(done.frame.insetBy(dx: 0.5, dy: 0.5).intersects(app.buttons[id].frame), "Close overlaps \(id)", line: line)
        }
        report += " done=\(done.frame.minX.rounded())..\(done.frame.maxX.rounded()) w\(done.frame.width.rounded())"
        let fit = XCTAttachment(screenshot: app.screenshot()); fit.name = "Header fit \(label) \(Int(headerWidth))pt: \(report)"; fit.lifetime = .keepAlways; add(fit)
    }

    /// The header in English, French and German at phone widths: 375 and the device's own on the iPhone, 440 on the iPad
    /// (each laid out at that width with `-imagesDebugEditorWidth`). One launch per test: XCUI keeps a stale tree after a
    /// relaunch inside one test.
    @MainActor
    private func headerFit(_ language: String, _ locale: String, done: String, width: CGFloat?, pad: Bool) throws {
        try XCTSkipIf(pad != (UIDevice.current.userInterfaceIdiom == .pad), "runs on the \(pad ? "iPad" : "iPhone")")
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(language))", "-AppleLocale", locale, "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture"]
        if let width { app.launchArguments += ["-imagesDebugEditorWidth", "\(Int(width))"] }
        if pad { app.launchArguments += ["-imagesDebugWideMinWidth", "1100"] }
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let production = app.buttons["home.production"]
        XCTAssertTrue(production.waitForExistence(timeout: 30)); production.tap()
        let kind = app.descendants(matching: .any).matching(identifier: "production.kind").firstMatch.buttons.element(boundBy: 1)
        XCTAssertTrue(kind.waitForExistence(timeout: 10)); kind.tap()
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        project.tap()
        if !app.buttons["images.editor.title"].waitForExistence(timeout: 10) {
            // XCUI sometimes keeps a stale tree after the editor opens: keep the screen as evidence anyway.
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "Header fit \(done) \(Int(width ?? 0))pt (screen)"; shot.lifetime = .keepAlways; add(shot)
            return XCTFail("The editor's header isn't in the accessibility tree (\(language), \(String(describing: width)))")
        }
        assertHeaderFits(app, done: done, width: width)
    }

    @MainActor func testHeaderFitEnglish375() throws { try headerFit("en", "en_US", done: "Close", width: 375, pad: false) }
    @MainActor func testHeaderFitFrench375() throws { try headerFit("fr", "fr_FR", done: "Fermer", width: 375, pad: false) }
    @MainActor func testHeaderFitGerman375() throws { try headerFit("de", "de_DE", done: "Schließen", width: 375, pad: false) }
    @MainActor func testHeaderFitEnglishPhone() throws { try headerFit("en", "en_US", done: "Close", width: nil, pad: false) }
    @MainActor func testHeaderFitFrenchPhone() throws { try headerFit("fr", "fr_FR", done: "Fermer", width: nil, pad: false) }
    @MainActor func testHeaderFitGermanPhone() throws { try headerFit("de", "de_DE", done: "Schließen", width: nil, pad: false) }
    @MainActor func testHeaderFitEnglish440() throws { try headerFit("en", "en_US", done: "Close", width: 440, pad: true) }
    @MainActor func testHeaderFitFrench440() throws { try headerFit("fr", "fr_FR", done: "Fermer", width: 440, pad: true) }
    @MainActor func testHeaderFitGerman440() throws { try headerFit("de", "de_DE", done: "Schließen", width: 440, pad: true) }

    /// P3 History (phone): Project menu › History lists Open › Invert › Rotate canvas; a tap on Open goes back to the opened
    /// image in one jump (the later rows stay, greyed), and a tap on the last row redoes both.
    @MainActor
    func testHistorySheetJumpsBack() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture"]
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        selectTool("adjustments", in: app)
        openAllAdjustments(app)
        app.buttons["images.operation.invert"].tap()
        XCTAssertTrue(waitFor { app.buttons["images.undo"].isEnabled })
        chooseFromProjectMenu("images.menu.rotate90", in: app)
        assertImageSize(1, 2, in: app)

        // Rows by id among any elements: the current one is a selected row, not a button.
        func row(_ index: Int) -> XCUIElement { app.descendants(matching: .any)["images.history.row.\(index)"].firstMatch }
        func openHistory() {
            chooseFromProjectMenu("images.menu.history", in: app)
            XCTAssertTrue(row(0).waitForExistence(timeout: 5))
        }
        openHistory()
        let open = row(0), invert = row(1), rotate = row(2)
        XCTAssertEqual([open.label, invert.label, rotate.label], ["Open", "Invert", "Rotate canvas"])
        XCTAssertTrue(rotate.isSelected, "The current step is the last row")
        XCTAssertFalse(app.buttons["images.history.row.2"].exists, "The current row is not a button")
        XCTAssertTrue(app.buttons["images.history.row.0"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "History sheet"; shot.lifetime = .keepAlways; add(shot)
        open.tap()
        XCTAssertTrue(waitFor { open.isSelected })
        XCTAssertTrue(rotate.exists && invert.exists, "Undone steps stay listed")
        let back = XCTAttachment(screenshot: app.screenshot()); back.name = "History jumped to Open"; back.lifetime = .keepAlways; add(back)
        app.buttons["images.history.done"].tap()
        assertImageSize(2, 1, in: app)
        XCTAssertFalse(app.buttons["images.undo"].isEnabled)
        XCTAssertTrue(app.buttons["images.redo"].isEnabled)
        // Forward again: both steps come back.
        openHistory()
        row(2).tap()
        XCTAssertTrue(waitFor { row(2).isSelected })
        app.buttons["images.history.done"].tap()
        assertImageSize(1, 2, in: app)
        XCTAssertFalse(app.buttons["images.redo"].isEnabled)
        app.buttons["images.editor.done"].tap()
        XCTAssertTrue(project.waitForExistence(timeout: 10))
    }

    /// The wide panel's tabs on any simulator: layout follows the window, so `-imagesDebugWideMinWidth 300` makes even a
    /// phone-sized window wide. Both tab ids exist, Properties starts selected, History switches the panel to the
    /// steps (shared EditorPanelTabs / EditorHistoryList, Photos' ids) with the opened image as the current step. (The pixel-exact
    /// layout test below needs an iPad-sized window.)
    @MainActor
    func testWidePanelTabsSwitchToHistoryOnAnyWindow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture",
                                "-imagesDebugWideMinWidth", "300"]
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        let properties = app.buttons["images.panel.tab.properties"], history = app.buttons["images.panel.tab.history"]
        XCTAssertTrue(properties.waitForExistence(timeout: 10) && history.exists)
        XCTAssertTrue(properties.isSelected); XCTAssertFalse(history.isSelected)
        XCTAssertEqual(properties.label, "Properties"); XCTAssertEqual(history.label, "History")
        XCTAssertGreaterThanOrEqual(properties.frame.height, 44)
        history.tap()
        XCTAssertTrue(history.isSelected); XCTAssertFalse(properties.isSelected)
        let first = app.descendants(matching: .any)["images.history.row.0"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.value as? String, "Current step")
        properties.tap()
        XCTAssertTrue(properties.isSelected); XCTAssertFalse(history.isSelected)
    }

    /// Task 4: wide Properties with no tool open shows Add (Photos, Files, Layer, Text) and Image (Size, Layers, Image
    /// size…), each a 44pt target; Image Size… opens the image size form and Text enters the Text tool. Forced wide on
    /// any window with `-imagesDebugWideMinWidth 300`.
    @MainActor
    func testWidePropertiesWithNoToolShowsAddAndImage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture",
                                "-imagesDebugWideMinWidth", "300"]
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        let pane = app.descendants(matching: .any)["images.inspector.none"].firstMatch
        XCTAssertTrue(pane.waitForExistence(timeout: 10), "No tool open: Properties shows Add and Image")
        for id in ["images.properties.add.photos", "images.properties.add.files", "images.properties.add.layer",
                   "images.properties.add.text", "images.image.resize"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.exists, id)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, id)
        }
        XCTAssertTrue(app.descendants(matching: .any)["images.image.size"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["images.image.layers"].firstMatch.exists)
        XCTAssertFalse(app.buttons["images.image.size"].exists, "Size is not a button")
        XCTAssertFalse(app.buttons["images.image.layers"].exists, "Layers is not a button")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Wide, no tool"; shot.lifetime = .keepAlways; add(shot)

        app.buttons["images.image.resize"].tap()
        let width = app.textFields["images.imageSize.width"]
        XCTAssertTrue(width.waitForExistence(timeout: 5), "Image Size… opens the image size form")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(width.waitForNonExistence(timeout: 5))

        app.buttons["images.properties.add.text"].tap()
        XCTAssertTrue(app.buttons["images.text.apply"].waitForExistence(timeout: 5), "Text enters the Text tool")
        XCTAssertFalse(pane.exists, "A tool open: its controls replace the pane")
    }

    /// P3 wide layout (iPad, mockup 5): the 60pt tool column (Erase shown, Layers not) with the colour pair, the canvas,
    /// and the 320pt panel — Properties | History over the always-open Layers panel — with the title in the bar and the zoom under the canvas.
    /// Turning the iPad keeps the tool and the open History tab. Runs on the iPad simulator; skips on a phone.
    @MainActor
    func testWideLayoutShowsToolColumnPanelTabsAndLayers() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture"]
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("The wide layout test runs on the iPad simulator") }
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        let column = app.descendants(matching: .any)["images.tools"].firstMatch
        XCTAssertTrue(column.waitForExistence(timeout: 10))
        // The column: tall and narrow, at the leading edge, with Erase and without Layers (its panel is always open).
        XCTAssertEqual(column.frame.width, 60, accuracy: 1)
        XCTAssertGreaterThan(column.frame.height, column.frame.width * 3)
        XCTAssertTrue(app.buttons["images.tool.erase"].exists)
        XCTAssertFalse(app.buttons["images.tool.layers"].exists)
        for id in ["images.colors.fg", "images.colors.bg", "images.colors.swap"] {
            let chip = app.buttons[id]
            XCTAssertTrue(chip.exists, id); XCTAssertTrue(chip.isHittable, id)
            XCTAssertGreaterThanOrEqual(chip.frame.width, 44, id); XCTAssertGreaterThanOrEqual(chip.frame.height, 44, id)
            XCTAssertLessThanOrEqual(chip.frame.maxX, column.frame.maxX + 1, id)
        }
        // The panel: tabs over Layers, at the trailing edge, 320pt.
        let properties = app.buttons["images.panel.tab.properties"], history = app.buttons["images.panel.tab.history"]
        XCTAssertTrue(properties.exists && history.exists)
        XCTAssertTrue(properties.isSelected)
        let layers = app.scrollViews["images.panel.layers.rows"]
        XCTAssertTrue(layers.exists)
        XCTAssertEqual(layers.frame.width, 320, accuracy: 1)
        XCTAssertEqual(layers.frame.maxX, app.windows.firstMatch.frame.maxX, accuracy: 1)
        XCTAssertGreaterThan(layers.frame.minY, properties.frame.maxY)
        XCTAssertTrue(layers.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'images.layers.row.'")).firstMatch.exists)
        XCTAssertTrue(app.buttons["images.layers.add"].exists)
        let canvas = app.otherElements["images.canvas"]
        XCTAssertTrue(canvas.exists)
        XCTAssertGreaterThanOrEqual(canvas.frame.minX, column.frame.maxX - 1)
        XCTAssertLessThanOrEqual(canvas.frame.maxX, layers.frame.minX + 1)
        // The bar: the title beside Close, above the column. The zoom is in the bar under the canvas.
        let title = app.buttons["images.editor.title"], zoom = app.buttons["images.canvas.tool.zoom"]
        XCTAssertTrue(title.exists && zoom.exists)
        XCTAssertEqual(title.frame.midY, app.buttons["images.editor.done"].frame.midY, accuracy: 8)
        XCTAssertLessThanOrEqual(title.frame.maxY, app.buttons["images.tool.move"].frame.minY)
        XCTAssertGreaterThanOrEqual(zoom.frame.minY, canvas.frame.maxY - 1)
        XCTAssertTrue(zoom.label.hasSuffix("%") || (zoom.value as? String ?? "").hasSuffix("%"), zoom.label)

        // Properties follows the tool: Brush shows its mode switch.
        app.buttons["images.tool.paint"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["images.panel.brush.mode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["images.tool.paint"].isSelected)
        let landscape = XCTAttachment(screenshot: app.screenshot()); landscape.name = "Wide layout landscape"; landscape.lifetime = .keepAlways; add(landscape)
        // Swap trades the chips' colours (their accessibility stays put); the colour picker opens from a chip.
        app.buttons["images.colors.swap"].tap()
        app.buttons["images.colors.fg"].tap()
        let pickerDone = app.buttons["images.colors.picker.done"]
        XCTAssertTrue(pickerDone.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Foreground color"].exists)
        let picker = XCTAttachment(screenshot: app.screenshot()); picker.name = "Foreground colour sheet"; picker.lifetime = .keepAlways; add(picker)
        pickerDone.tap()
        XCTAssertTrue(pickerDone.waitForNonExistence(timeout: 5))

        // History: the steps, newest last; the Project menu leaves History out on wide layouts.
        history.tap()
        XCTAssertTrue(history.isSelected)
        XCTAssertTrue(app.descendants(matching: .any)["images.history.row.0"].waitForExistence(timeout: 5))
        openProjectMenu(app)
        XCTAssertTrue(app.buttons["images.menu.imageSize"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["images.menu.history"].exists)
        app.buttons["images.menu.imageSize"].tap()
        XCTAssertTrue(app.buttons["images.imageSize.apply"].waitForExistence(timeout: 5))

        // Turning the iPad keeps the open sheet, the tool and the tab.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["images.imageSize.apply"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(column.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["images.tool.paint"].isSelected)
        XCTAssertTrue(app.buttons["images.panel.tab.history"].isSelected)
        XCTAssertTrue(app.descendants(matching: .any)["images.history.row.0"].exists)
        let portrait = XCTAttachment(screenshot: app.screenshot()); portrait.name = "Wide layout portrait"; portrait.lifetime = .keepAlways; add(portrait)
        app.buttons["images.editor.done"].tap()
        XCTAssertTrue(project.waitForExistence(timeout: 10))
    }

    /// A real compact ↔ wide switch mid-edit (iPad, with the wide threshold raised so portrait is compact and landscape
    /// wide): a layer name being typed and an open Position & size sheet both survive the switch both ways, with what
    /// was typed, and nothing commits (Undo stays off) until Return.
    @MainActor
    func testLayoutSwitchKeepsRenameAndPositionSheet() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture",
                                "-imagesDebugWideMinWidth", "1100"]
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("The layout switch test runs on the iPad simulator") }
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        let tab = app.buttons["images.panel.tab.properties"], undo = app.buttons["images.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertFalse(tab.exists, "Portrait is compact with the raised threshold")
        XCTAssertFalse(undo.isEnabled)

        // Rename the layer on the phone-style Layers inspector, without committing.
        selectTool("layers", in: app)
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'images.layers.row.' AND selected == true")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        let old = selected.label
        selected.tap()
        let field = app.textFields["images.layers.rename"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count + 2) + "Sky")
        XCTAssertEqual(field.value as? String, "Sky")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "Landscape is wide")
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The wide Layers panel takes over the name being typed")
        XCTAssertEqual(field.value as? String, "Sky")
        XCTAssertFalse(undo.isEnabled, "The switch committed nothing")
        let wideShot = XCTAttachment(screenshot: app.screenshot()); wideShot.name = "Rename kept, wide"; wideShot.lifetime = .keepAlways; add(wideShot)

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(tab.waitForNonExistence(timeout: 10))
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Sky")
        XCTAssertFalse(undo.isEnabled)
        field.typeText("\n")
        XCTAssertTrue(layerRow("Sky", in: app).waitForExistence(timeout: 5), "Return commits the name")
        XCTAssertTrue(waitFor { undo.isEnabled })

        // Position & size open across the switch, with a typed X.
        selectTool("move", in: app)
        app.buttons["images.move.actions"].tap()
        let position = app.buttons["images.move.position"]
        XCTAssertTrue(position.waitForExistence(timeout: 5)); position.tap()
        let x = app.textFields["images.move.position.x"]
        XCTAssertTrue(x.waitForExistence(timeout: 5)); x.tap()
        x.doubleTap() // selects the whole number, so the next keystroke replaces it
        x.typeText("5")
        XCTAssertEqual(x.value as? String, "5")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        XCTAssertTrue(x.exists, "Position & size stays open")
        XCTAssertEqual(x.value as? String, "5")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(tab.waitForNonExistence(timeout: 10))
        XCTAssertEqual(x.value as? String, "5")
        app.buttons["images.move.position.cancel"].tap()
        XCTAssertTrue(x.waitForNonExistence(timeout: 5))
        assertImageSize(2, 1, in: app)
        app.buttons["images.editor.done"].tap()
        XCTAssertTrue(project.waitForExistence(timeout: 10))
    }

    /// Task 4: on a fold's flat half with no tool open, the same pane as wide Properties lies below the crease and above
    /// the tool strip, its tiles reachable; opening a tool replaces it.
    @MainActor
    func testTabletopFlatHalfShowsAddAndImage() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture",
                                "-debug.hingePosture", "partiallyOpen", "-imagesDebugTabletopAnyWindow", "YES"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        let strip = app.descendants(matching: .any)["images.tools"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        let crease = app.windows.firstMatch.frame.midY
        let pane = app.descendants(matching: .any)["images.inspector.none"].firstMatch
        XCTAssertTrue(pane.waitForExistence(timeout: 5), "The flat half shows the pane with no tool open")
        XCTAssertGreaterThanOrEqual(pane.frame.minY, crease - 1, "The pane lies below the crease")
        let photos = app.buttons["images.properties.add.photos"]
        XCTAssertTrue(photos.exists && photos.isHittable)
        XCTAssertGreaterThanOrEqual(photos.frame.minY, crease - 1)
        XCTAssertLessThanOrEqual(photos.frame.maxY, strip.frame.minY + 1, "The tiles sit above the tool strip")
        XCTAssertTrue(app.buttons["images.properties.add.text"].isHittable)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Tabletop, no tool pane"; shot.lifetime = .keepAlways; add(shot)

        selectTool("paint", in: app)
        XCTAssertTrue(inspector(in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(pane.waitForNonExistence(timeout: 5), "A tool's panel replaces the pane")
        app.buttons["studio.panel.close"].tap()
        XCTAssertTrue(pane.waitForExistence(timeout: 5), "Closing the tool brings the pane back")
    }

    /// P3 tabletop (a half-open fold): the title and the canvas sit on the upright half above the crease; the canvas's
    /// bar, the tool strip and the open tool's panel, Move bar or Crop bar lie on the flat half below it. Nothing
    /// spans the crease. Debug posture `partiallyOpen`; `-imagesDebugTabletopAnyWindow` takes the crease as the window's
    /// midline on whichever display is showing (the Duo simulator boots folded and only DeviceHub can unfold it).
    @MainActor
    func testTabletopPutsCanvasAboveCrease() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture",
                                "-debug.hingePosture", "partiallyOpen", "-imagesDebugTabletopAnyWindow", "YES"]
        // The Duo simulator attaches a hardware keyboard, so a stand-in takes the keyboard's place there; the iPad raises
        // its real on-screen keyboard.
        if UIDevice.current.userInterfaceIdiom == .phone { app.launchArguments += ["-imagesDebugKeyboardHeight", "300"] }
        // Runs on the Duo (Xcode 27.1) and on the iPad (portrait, the crease across its middle).
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        let canvas = app.otherElements["images.canvas"], strip = app.descendants(matching: .any)["images.tools"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 10) && strip.waitForExistence(timeout: 5))
        let crease = app.windows.firstMatch.frame.midY
        func assertSplit(_ below: XCUIElement, _ what: String, line: UInt = #line) {
            XCTAssertLessThanOrEqual(canvas.frame.maxY, crease + 1, "The canvas stays above the crease (\(what))", line: line)
            XCTAssertGreaterThanOrEqual(canvas.frame.height, 120, "The canvas fills the upright half (\(what))", line: line)
            XCTAssertGreaterThanOrEqual(below.frame.minY, crease - 1, "\(what) lies below the crease", line: line)
            XCTAssertGreaterThanOrEqual(strip.frame.minY, crease - 1, "The tool strip lies below the crease (\(what))", line: line)
        }
        assertSplit(strip, "the tool strip")
        XCTAssertLessThanOrEqual(app.buttons["images.editor.title"].frame.maxY, crease, "The title row sits on the upright half")
        let zoom = app.buttons["images.canvas.tool.zoom"]
        XCTAssertTrue(zoom.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(zoom.frame.minY, crease - 1, "The canvas's bar leads the flat half")
        let idle = XCTAttachment(screenshot: app.screenshot()); idle.name = "Tabletop, no tool"; idle.lifetime = .keepAlways; add(idle)

        selectTool("paint", in: app)
        let inspector = self.inspector(in: app)
        XCTAssertTrue(inspector.waitForExistence(timeout: 5))
        assertSplit(inspector, "the Brush panel")
        let brush = XCTAttachment(screenshot: app.screenshot()); brush.name = "Tabletop, Brush"; brush.lifetime = .keepAlways; add(brush)

        selectTool("move", in: app)
        let moveBar = app.descendants(matching: .any)["images.move.bar"].firstMatch
        XCTAssertTrue(moveBar.waitForExistence(timeout: 5))
        assertSplit(moveBar, "the Move bar")
        let move = XCTAttachment(screenshot: app.screenshot()); move.name = "Tabletop, Move"; move.lifetime = .keepAlways; add(move)

        // An inline layer rename on the flat half: the keyboard rises over it, the field stays in view above the
        // keyboard and takes every keystroke, and Return commits exactly one step.
        selectTool("layers", in: app)
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'images.layers.row.' AND selected == true")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        let old = selected.label
        selected.tap()
        let field = app.textFields["images.layers.rename"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count + 2) + "Skyline")
        XCTAssertEqual(field.value as? String, "Skyline", "Every keystroke lands")
        XCTAssertTrue(field.isHittable, "The field stays on screen")
        // The stand-in on the Duo (it attaches a hardware keyboard); on the iPad the real keyboard, when the simulator
        // raises it (XCTest's hardware keyboard state decides).
        // (The Duo reports a keyboard element with a bogus frame even with none on screen, so it is ignored there.)
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let keyboard = phone ? app.otherElements["images.debug.keyboard"] : app.keyboards.firstMatch
        if phone { XCTAssertTrue(keyboard.exists, "A keyboard covers the flat half") }
        if keyboard.exists {
            // The editor's bottom is the keyboard's safe area, a couple of points under the keyboard's own frame.
            XCTAssertLessThan(field.frame.midY, keyboard.frame.minY, "The field stays above the keyboard")
            XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY + 4, "The field stays above the keyboard")
        }
        XCTAssertGreaterThanOrEqual(field.frame.minY, app.buttons["images.editor.done"].frame.maxY, "…and below the bar")
        let typing = XCTAttachment(screenshot: app.screenshot()); typing.name = "Tabletop, renaming"; typing.lifetime = .keepAlways; add(typing)
        let undo = app.buttons["images.undo"]
        let couldUndo = undo.isEnabled
        // A transient blur (the Add menu over the field takes focus) commits nothing: the field stays with its text.
        // (The menu may close at once as the keyboard leaves and the layout settles; either way the field blurred.)
        app.buttons["images.layers.add"].tap()
        let menuItem = app.buttons.matching(NSPredicate(format: "label IN %@", ["Add layer", "Empty layer"])).firstMatch
        let blurred = menuItem.waitForExistence(timeout: 3) && (field.value(forKey: "hasKeyboardFocus") as? Bool) != true
        XCTContext.runActivity(named: blurred ? "The menu took the field's focus" : "The menu closed before it could be checked") { _ in }
        if menuItem.exists { field.tap(); XCTAssertTrue(menuItem.waitForNonExistence(timeout: 5)) } // dismisses the menu
        Thread.sleep(forTimeInterval: 0.6) // past the hand-over grace
        XCTAssertTrue(field.exists, "The rename stays open")
        XCTAssertEqual(field.value as? String, "Skyline")
        XCTAssertEqual(undo.isEnabled, couldUndo, "Nothing committed")
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        XCTAssertTrue(waitFor { (field.value(forKey: "hasKeyboardFocus") as? Bool) == true })
        field.typeText("\n")
        XCTAssertTrue(layerRow("Skyline", in: app).waitForExistence(timeout: 5), "Return commits the name")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitFor { undo.isEnabled })
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        assertSplit(strip, "the tool strip after the rename")
        undo.tap()
        XCTAssertTrue(layerRow(old, in: app).waitForExistence(timeout: 5), "One undo reverts the rename: it was one step")
        XCTAssertEqual(undo.isEnabled, couldUndo, "…and only one")
        app.buttons["images.editor.done"].tap()
        XCTAssertTrue(project.waitForExistence(timeout: 10))
    }

    @MainActor
    func testEditRotateSaveRelaunchRenameShareAndDelete() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let folder = UUID().uuidString
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", folder, "-imagesTestFixture"]
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        selectTool("adjustments",in:app)
        openAllAdjustments(app)
        app.buttons["images.operation.invert"].tap()
        // The bar's title says the image's name and its state.
        XCTAssertTrue(waitFor(timeout: 10) { app.buttons["images.editor.title"].label.contains("Editing…") }, app.buttons["images.editor.title"].label)
        app.buttons["images.undo"].tap()
        app.buttons["images.redo"].tap()
        chooseFromProjectMenu("images.menu.rotate90", in: app)
        assertImageSize(1, 2, in: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["images.editor.done"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["images.undo"].isEnabled)
        XCUIDevice.shared.orientation = .portrait
        app.buttons["images.editor.done"].tap()
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        app.terminate()
        app.launchArguments.removeAll { $0 == "-imagesTestFixture" }
        app.launch()
        openImages(app)
        XCTAssertTrue(project.waitForExistence(timeout: 10)); project.tap()
        assertImageSize(1, 2, in: app)
        XCTAssertFalse(app.buttons["images.undo"].isEnabled)
        let reopened = XCTAttachment(screenshot:app.screenshot())
        reopened.name = "Images saved project reopened"
        reopened.lifetime = .keepAlways
        add(reopened)
        // Share, in the Project menu: a PNG.
        chooseFromProjectMenu("images.project.share", in: app)
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10) || app.buttons["Copy"].waitForExistence(timeout: 5))
        // Dismiss the system share sheet, retaining the live editor.
        let activity = app.otherElements["ActivityListView"]
        // Tap the dimmed area above the medium sheet.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(activity.waitForNonExistence(timeout: 10))
        app.buttons["images.editor.done"].tap()
        XCTAssertTrue(app.buttons["images.editor.done"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        project.press(forDuration: 1); app.buttons["Rename"].tap()
        let rename = app.alerts["Rename Image"]
        XCTAssertTrue(rename.waitForExistence(timeout:5))
        // SwiftUI's alert text field does not retain its identifier on iOS 27.
        let field = rename.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap()
        let old = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + "Renamed")
        // The alert slides up with the keyboard; tapping Save mid-slide misses it.
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let save = rename.buttons["Save"]
        var settled = save.frame
        for _ in 0..<10 { Thread.sleep(forTimeInterval: 0.3); if save.frame == settled { break }; settled = save.frame }
        save.tap()
        XCTAssertTrue(app.buttons["images.project.Renamed"].waitForExistence(timeout: 10))
        app.buttons["images.project.Renamed"].press(forDuration: 1); app.buttons["Delete"].tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["images.project.Renamed"].exists)
        app.buttons["images.project.Renamed"].press(forDuration: 1); app.buttons["Delete"].tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["images.import"].waitForExistence(timeout: 10))
    }

    // MARK: Ask Senko (P4 Task 5)

    @MainActor
    private func askElement(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// Whether the test image, whose left half is red, shows whole above `top`: its red ends in the canvas's `card` with
    /// a margin under it, where a sheet drawn over it would cut it off.
    @MainActor
    private func pictureClears(_ top: CGFloat, in card: CGRect, _ app: XCUIApplication) -> Bool {
        guard let image = app.screenshot().image.cgImage, card.minY < top else { return false }
        let scale = CGFloat(image.width) / app.windows.firstMatch.frame.width
        let column = CGRect(x: (card.minX + card.width * 0.3) * scale, y: card.minY * scale, width: 1, height: (top - card.minY) * scale).integral
        guard let strip = image.cropping(to: column) else { return false }
        var bytes = [UInt8](repeating: 0, count: strip.height * 4)
        guard let context = CGContext(data: &bytes, width: 1, height: strip.height, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        context.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: strip.height))
        let red = (0..<strip.height).filter { bytes[$0 * 4] > 230 && bytes[$0 * 4 + 1] < 40 && bytes[$0 * 4 + 2] < 40 }
        guard let first = red.first, let last = red.last else { return false }
        return CGFloat(last - first) > 8 * scale && CGFloat(strip.height - 1 - last) >= 8 * scale
    }

    @MainActor
    private func launchAsk(_ fake: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture",
                                "-imagesAskFake", fake]
        app.launch()
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        XCTAssertTrue(app.descendants(matching: .any)["images.canvas"].firstMatch.waitForExistence(timeout: 10))
        return app
    }

    /// The key host's empty input view on the iPad: no keyboard or shortcuts bar while editing or with a Layers menu open,
    /// the Text panel's field still types (its own keyboard), and ⌘Z reaches the host again afterwards.
    @MainActor
    func testKeyHostShowsNoBarAndTakesKeysBackAfterText() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-imagesTestFolder", UUID().uuidString, "-imagesTestFixture"]
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Runs on the iPad simulator") }
        openImages(app)
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 15)); project.tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'images.layers.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(app.keyboards.count, 0, "no keyboard or shortcuts bar while editing")
        let idle = XCTAttachment(screenshot: app.screenshot()); idle.name = "ipad-hw-keyboard-idle"; idle.lifetime = .keepAlways; add(idle)
        let before = rows.count
        app.buttons["images.layers.add"].tap()
        let item = app.buttons["Add layer"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertEqual(app.keyboards.count, 0, "no keyboard with the + menu open")
        let menu = XCTAttachment(screenshot: app.screenshot()); menu.name = "ipad-hw-keyboard-add-menu"; menu.lifetime = .keepAlways; add(menu)
        item.tap()
        XCTAssertTrue(waitFor { rows.count == before + 1 })
        // The Text panel's field takes the typing, then another tool hands the keys back to the host: ⌘Z undoes the layer.
        app.buttons["images.tool.text"].tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Your text' OR label == 'Your text'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap(); field.typeText("Hi")
        // (Once typed, the field reports its value rather than its placeholder.)
        let typed = app.descendants(matching: .any).matching(NSPredicate(format: "value == 'Hi'")).firstMatch
        XCTAssertTrue(typed.waitForExistence(timeout: 5), "the field types")
        let typing = XCTAttachment(screenshot: app.screenshot()); typing.name = "ipad-hw-keyboard-text"; typing.lifetime = .keepAlways; add(typing)
        app.buttons["images.tool.paint"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(app.keyboards.count, 0)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(waitFor { rows.count == before }, "⌘Z reached the host after the Text panel: \(rows.count)")
    }

    /// P4: the phone's Layers panel is P3's wide arrangement (Blend + Opacity, the rows in their own scroller, the icon
    /// toolbar) at most 45% of the window, the first row whole and the others a scroll away, the canvas keeping the rest; Ask
    /// Senko's panel still lies over it. Android twin: ImagesLayersTest.phoneLayersPanelLeavesCanvasRoom.
    @MainActor
    func testPhoneLayersPanelLeavesCanvasRoom() throws {
        continueAfterFailure = false
        let app = launchAsk("YES")
        if app.buttons["images.panel.tab.properties"].exists { throw XCTSkip("a phone test") }
        selectTool("layers", in: app)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'images.layers.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<3 { addLayer(in: app) }
        XCTAssertTrue(waitFor { rows.count >= 4 })
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "phone-layers"; shot.lifetime = .keepAlways; add(shot)
        let window = app.windows.firstMatch.frame
        let canvas = app.descendants(matching: .any)["images.canvas"].firstMatch.frame
        let panel = panel(in: app).frame
        let list = app.scrollViews["images.panel.layers.rows"]
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the rows have their own scroller")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        // The panel: from the canvas's bottom to its own.
        let height = panel.maxY - canvas.maxY
        XCTAssertLessThanOrEqual(height, window.height * 0.45 + 1, "panel \(height) of \(window.height)")
        XCTAssertGreaterThanOrEqual(canvas.height, window.height * 0.3, "canvas \(canvas.height) of \(window.height)")
        // On a short phone the share holds two rows and a part of the third: it opens at the top, and the rows scroll.
        func whole(_ row: XCUIElement) -> Bool { list.frame.insetBy(dx: 0, dy: -1).contains(row.frame) }
        XCTAssertTrue(whole(rows.element(boundBy: 0)), "the first row in view: \(rows.element(boundBy: 0).frame) \(list.frame)")
        let last = rows.element(boundBy: rows.count - 1)
        for _ in 0..<4 where !whole(last) { list.swipeUp(velocity: .slow) }
        XCTAssertTrue(whole(last), "the last row scrolls into view: \(last.frame) \(list.frame)")
        for id in ["dup", "mask", "group", "delete", "add"] {
            let button = app.buttons["images.layers.\(id)"]
            XCTAssertTrue(button.exists && panel.contains(button.frame), id)
        }
        XCTAssertTrue(app.buttons["images.panel.layers.blend"].exists)
        // The key host raises no keyboard over a Layers menu on the iPhone either: Blend, then +.
        app.buttons["images.panel.layers.blend"].tap()
        let normal = app.buttons["Normal"].firstMatch
        XCTAssertTrue(normal.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertEqual(app.keyboards.count, 0, "no keyboard with the Blend menu open")
        let blendMenu = XCTAttachment(screenshot: app.screenshot()); blendMenu.name = "phone-layers-blend-menu"; blendMenu.lifetime = .keepAlways; add(blendMenu)
        normal.tap()
        app.buttons["images.layers.add"].tap()
        let addItem = app.buttons["Add layer"].firstMatch, emptyItem = app.buttons["Empty layer"].firstMatch
        XCTAssertTrue(waitFor { addItem.exists || emptyItem.exists })
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertEqual(app.keyboards.count, 0, "no keyboard with the + menu open")
        (addItem.exists ? addItem : emptyItem).tap()
        app.buttons["images.ask"].tap()
        XCTAssertTrue(askElement(app, "images.ask.panel").waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let ask = XCTAttachment(screenshot: app.screenshot()); ask.name = "phone-layers-ask"; ask.lifetime = .keepAlways; add(ask)
        app.buttons["images.ask.minimize"].tap()
        XCTAssertTrue(waitFor { !askElement(app, "images.ask.panel").exists })
    }

    /// A group's Blend menu lists Pass Through first; picking it sets the group back. A pixel layer's never lists it.
    @MainActor
    func testGroupBlendOffersPassThrough() throws {
        continueAfterFailure = false
        let app = launchAsk("YES")
        if app.buttons["images.panel.tab.properties"].exists { throw XCTSkip("a phone test") }
        selectTool("layers", in: app)
        addLayer(in: app)
        let group = app.buttons["images.layers.group"]
        XCTAssertTrue(group.waitForExistence(timeout: 5)); group.tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'images.layers.row.'"))
        XCTAssertTrue(waitFor { rows.firstMatch.label.hasPrefix("Group") }, "a group on top: \(rows.firstMatch.label)")
        let blend = app.buttons["images.panel.layers.blend"]
        XCTAssertEqual(blend.value as? String, "Pass Through")
        // Multiply, then back to Pass Through: the first item.
        blend.tap()
        XCTAssertTrue(app.buttons["Multiply"].waitForExistence(timeout: 5)); app.buttons["Multiply"].tap()
        XCTAssertTrue(waitFor { blend.value as? String == "Multiply" })
        blend.tap()
        let pass = app.buttons["Pass Through"].firstMatch
        XCTAssertTrue(pass.waitForExistence(timeout: 5))
        XCTAssertLessThan(pass.frame.minY, app.buttons["Normal"].firstMatch.frame.minY, "Pass Through comes first")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "group-blend-menu"; shot.lifetime = .keepAlways; add(shot)
        pass.tap()
        XCTAssertTrue(waitFor { blend.value as? String == "Pass Through" })
        // The layer inside the group: no Pass Through.
        let child = rows.element(boundBy: 1)
        XCTAssertTrue(child.waitForExistence(timeout: 5)); child.tap()
        XCTAssertTrue(waitFor { blend.value as? String != "Pass Through" })
        blend.tap()
        XCTAssertTrue(app.buttons["Multiply"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Pass Through"].exists)
        app.buttons["Multiply"].tap()
    }

    /// Text on screen containing `text` (the panel's transcript draws the chat's own message cells).
    @MainActor
    private func transcriptText(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch
    }

    /// The panel's field: types `text` and sends it.
    @MainActor
    private func askSend(_ app: XCUIApplication, _ text: String) {
        let field = askElement(app, "images.ask.field")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text)
        app.buttons["images.ask.send"].tap()
    }

    /// The bar's Senko mark opens the chat panel at half (no chip: nothing is selected). A scripted message adds a
    /// layer and says so; the panel collapses while Senko edits and Done stays usable; the panel's Undo takes the message
    /// back. Closed and reopened, the panel shows the earlier messages (phase 4 Task 2).
    @MainActor
    func testAskSenkoEditsAndUndoes() {
        continueAfterFailure = false
        let app = launchAsk("YES")
        let wide = app.buttons["images.panel.tab.properties"].exists
        if !wide { selectTool("layers", in: app) }
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'images.layers.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        let before = rows.count
        let open = app.buttons["images.ask"]
        XCTAssertTrue(open.waitForExistence(timeout: 5)); XCTAssertTrue(open.isHittable)
        if wide { XCTAssertEqual(open.label, "Ask Senko", "the wide header's pill names it") }
        open.tap()
        XCTAssertTrue(askElement(app, "images.ask.panel").waitForExistence(timeout: 10))
        let grabber = askElement(app, "images.ask.grabber")
        let sheet = grabber.waitForExistence(timeout: 5)
        if sheet { XCTAssertEqual(grabber.value as? String, "Half height", "the panel opens at half") }
        XCTAssertFalse(askElement(app, "images.ask.chip").exists, "no selection: no chip")
        XCTAssertTrue(askElement(app, "images.ask.context").exists, "the active layer's name")
        // The sheet at half: the photo fits into what is left of the canvas, so an edit's result is in view.
        // The canvas's card keeps its room and may run under the sheet, so the picture is read from the screen.
        let card = askElement(app, "images.canvas"), panel = askElement(app, "images.ask.panel")
        if sheet { XCTAssertTrue(waitFor(timeout: 5) { pictureClears(panel.frame.minY, in: card.frame, app) },
                                 "the photo in \(card.frame) above the panel \(panel.frame)") }
        let opened = XCTAttachment(screenshot: app.screenshot()); opened.name = "Ask Senko panel"; opened.lifetime = .keepAlways; add(opened)
        askSend(app, "Add a layer")
        if sheet { XCTAssertTrue(waitFor(timeout: 15) { grabber.value as? String == "Collapsed" }, "the panel collapses while Senko edits") }
        XCTAssertTrue(app.buttons["images.editor.done"].isEnabled, "Done stays usable while Ask runs")
        XCTAssertTrue(waitFor(timeout: 20) { !askElement(app, "images.ask.stop").exists }, "the message ends")
        XCTAssertTrue(waitFor(timeout: 10) { rows.count == before + 1 }, "Senko's layer is in Layers: \(rows.count)")
        if sheet, grabber.value as? String == "Collapsed" { askElement(app, "images.ask.expand").tap() }
        let undo = askElement(app, "images.ask.undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "Updated by Senko, with Undo")
        if sheet { XCTAssertTrue(waitFor(timeout: 5) { pictureClears(panel.frame.minY, in: card.frame, app) }, "still above it with the reply open") }
        XCTAssertTrue(askElement(app, "images.ask.updated").exists)
        XCTAssertTrue(transcriptText(app, containing: "a new layer").waitForExistence(timeout: 10), "Senko says what it did")
        let done = XCTAttachment(screenshot: app.screenshot()); done.name = "Ask Senko updated"; done.lifetime = .keepAlways; add(done)
        undo.tap()
        XCTAssertTrue(waitFor(timeout: 10) { !askElement(app, "images.ask.undo").exists }, "Undo is spent")
        askElement(app, "images.ask.minimize").tap()
        XCTAssertTrue(waitFor { !askElement(app, "images.ask.panel").exists }, "✕ closes the panel")
        XCTAssertTrue(waitFor(timeout: 10) { rows.count == before }, "Undo took the message back: \(rows.count)")
        app.buttons["images.ask"].tap()
        XCTAssertTrue(askElement(app, "images.ask.panel").waitForExistence(timeout: 10))
        XCTAssertTrue(transcriptText(app, containing: "Add a layer").waitForExistence(timeout: 10),
                      "reopened, the panel shows the earlier messages")
        askElement(app, "images.ask.minimize").tap()
        XCTAssertTrue(waitFor { !askElement(app, "images.ask.panel").exists })
        app.buttons["images.editor.done"].tap()
        XCTAssertTrue(app.buttons["images.library.add"].waitForExistence(timeout: 10))
    }

    /// A marquee, then the canvas menu's Ask Senko: the panel opens with the selection on its chip, and the scripted
    /// picture fills the selection as a "Senko fill" layer.
    @MainActor
    func testAskFillFromContextMenu() {
        continueAfterFailure = false
        let app = launchAsk("PICTURE")
        let canvas = app.descendants(matching: .any)["images.canvas"].firstMatch
        selectTool("selection", in: app)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).press(forDuration: 0.05,
            thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.7)))
        XCTAssertTrue(app.descendants(matching: .any)["images.canvas.ants"].firstMatch.waitForExistence(timeout: 5))
        // The menu opens where a long press doesn't draw: Move.
        selectTool("move", in: app)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.2)
        let item = askElement(app, "images.menu.askSenko")
        XCTAssertTrue(item.waitForExistence(timeout: 10), "Ask Senko ends the canvas menu")
        let menu = XCTAttachment(screenshot: app.screenshot()); menu.name = "Canvas menu with Ask Senko"; menu.lifetime = .keepAlways; add(menu)
        item.tap()
        let chip = askElement(app, "images.ask.chip")
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the selection's chip")
        let words = chip.staticTexts.firstMatch.label
        XCTAssertTrue(words.hasPrefix("Selection · ") && words.hasSuffix(" px"), words)
        askSend(app, "Fill it with a flower")
        XCTAssertTrue(waitFor(timeout: 30) { !askElement(app, "images.ask.stop").exists }, "the message ends")
        let grabber = askElement(app, "images.ask.grabber")
        if grabber.exists, grabber.value as? String == "Collapsed" { askElement(app, "images.ask.expand").tap() }
        XCTAssertTrue(askElement(app, "images.ask.undo").waitForExistence(timeout: 10), "Updated by Senko, with Undo")
        XCTAssertTrue(askElement(app, "images.ask.updated").exists)
        XCTAssertTrue(transcriptText(app, containing: "as a new layer").waitForExistence(timeout: 30), "Senko says what it did")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Ask Senko selection fill"; shot.lifetime = .keepAlways; add(shot)
        askElement(app, "images.ask.minimize").tap()
        XCTAssertTrue(waitFor { !askElement(app, "images.ask.panel").exists })
        if !app.buttons["images.panel.tab.properties"].exists { selectTool("layers", in: app) }
        let fill = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'images.layers.row.' AND label CONTAINS %@", "Senko fill")).firstMatch
        XCTAssertTrue(fill.waitForExistence(timeout: 10), "a Senko fill row in Layers")
        app.buttons["images.editor.done"].tap()
        XCTAssertTrue(app.buttons["images.library.add"].waitForExistence(timeout: 10))
    }

    /// The Move bar's Senko mark opens the panel with the selection on its chip, which can be removed.
    @MainActor
    func testAskFromTheMoveBarShowsTheChip() {
        continueAfterFailure = false
        let app = launchAsk("YES")
        let canvas = app.descendants(matching: .any)["images.canvas"].firstMatch
        selectTool("selection", in: app)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).press(forDuration: 0.05,
            thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.7)))
        XCTAssertTrue(app.descendants(matching: .any)["images.canvas.ants"].firstMatch.waitForExistence(timeout: 5))
        selectTool("move", in: app)
        let ask = app.buttons["images.move.ask"]
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        ask.tap()
        let chip = askElement(app, "images.ask.chip")
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the selection's chip")
        askElement(app, "images.ask.chip.remove").tap()
        XCTAssertTrue(waitFor { !askElement(app, "images.ask.chip").exists }, "the chip can be removed")
        askElement(app, "images.ask.minimize").tap()
        XCTAssertTrue(waitFor { !askElement(app, "images.ask.panel").exists })
    }

    /// Done while Senko works: the panel's chat stops, what it did squashes into at most one step, and the editor closes
    /// cleanly.
    @MainActor
    func testDoneMidRunStopsAskAndCloses() {
        continueAfterFailure = false
        let app = launchAsk("YES")
        app.buttons["images.ask"].tap()
        XCTAssertTrue(askElement(app, "images.ask.panel").waitForExistence(timeout: 10))
        askSend(app, "Add a layer")
        let done = app.buttons["images.editor.done"]
        XCTAssertTrue(done.isEnabled, "Done stays usable while Ask runs")
        done.tap()
        let project = app.buttons["images.project.UI Test Image"]
        XCTAssertTrue(project.waitForExistence(timeout: 20), "the editor closed")
        XCTAssertFalse(askElement(app, "images.ask.panel").exists)
        project.tap()
        chooseFromProjectMenu("images.menu.history", in: app)
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'images.history.row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        // Open, and Senko's message as one step at most (it may have stopped before its first change).
        XCTAssertLessThanOrEqual(rows.count, 2, "one step at most: \(rows.count)")
        if rows.count == 2 { XCTAssertTrue(askElement(app, "images.history.row.1").label.contains("Senko"), askElement(app, "images.history.row.1").label) }
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "History after Done mid-run"; shot.lifetime = .keepAlways; add(shot)
    }

    /// No model set up: a send offers "Open AI Settings" at the top of the panel's conversation; it closes the editor
    /// first (every change saved), then Settings › Providers opens.
    @MainActor
    func testWithNoModelThePanelOffersAISettings() {
        continueAfterFailure = false
        let app = launchAsk("NOMODEL")
        app.buttons["images.ask"].tap()
        XCTAssertTrue(askElement(app, "images.ask.panel").waitForExistence(timeout: 10))
        askSend(app, "Add a layer")
        let settings = app.buttons["images.ask.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "no model: the panel offers AI settings")
        XCTAssertEqual(settings.label, "Open AI Settings")
        settings.tap()
        XCTAssertTrue(waitFor(timeout: 20) { !app.buttons["images.editor.done"].exists }, "the editor closes first")
        XCTAssertFalse(askElement(app, "images.ask.panel").exists)
    }
}
