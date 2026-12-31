package com.usesenko.app.images

import com.usesenko.app.decks.office.SlidesSharedCases
import com.usesenko.app.R
import com.usesenko.app.images.ui.ImagesBlendModes
import com.usesenko.app.images.ui.ImagesCommandLabels
import com.usesenko.app.images.ui.ImagesHistoryLabels
import com.usesenko.app.images.ui.ImagesHistoryState
import com.usesenko.app.images.ui.ImagesParameter
import com.usesenko.app.images.ui.ImagesParameterControl
import com.usesenko.app.images.ui.control
import com.usesenko.app.images.ui.defaultBool
import com.usesenko.app.images.ui.defaultNumber
import com.usesenko.app.images.ui.sliderText
import com.usesenko.app.images.ui.sliderValueText
import java.io.File
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.assertFalse
import com.usesenko.app.images.ui.toolIconName
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import com.usesenko.app.images.ui.ImagesCanvasZoom.Step as ZoomStep
import com.usesenko.app.images.ImagesTools.Inspector as Panel
import com.usesenko.app.decks.office.SlideCanvas.Start as StartRule
import com.usesenko.app.images.ui.ImagesAddMenu.Action as AddAction
import com.usesenko.app.images.ui.ImagesCanvasBarRules.Arrangement as A
import com.usesenko.app.images.ui.ImagesCanvasBarRules.WideArrangement as W

class ImagesChromeTest {
    @Test fun imageSizeDialogStateRoundTripsThroughSavedInstanceState() {
        val scope = androidx.compose.runtime.saveable.SaverScope { true }
        val draft = com.usesenko.app.images.ui.ImagesImageSizeDraft.of(4000, 3000).setWidth("2000").withLocked(false)
        val saver = com.usesenko.app.images.ui.ImagesImageSizeDraft.Saver
        assertEquals(draft, saver.restore(with(saver) { scope.save(draft) }!!))
        val request = com.usesenko.app.images.ui.ImageSizeRequest(4000, 3000, ImageIdentity(java.util.UUID.randomUUID(), 3, 9))
        val requests = com.usesenko.app.images.ui.ImageSizeRequest.Saver
        assertEquals(request, requests.restore(with(requests) { scope.save(request) }!!))
        val bare = com.usesenko.app.images.ui.ImageSizeRequest(10, 20, null)
        assertEquals(bare, requests.restore(with(requests) { scope.save(bare) }!!))
    }

    private val rows = SlidesSharedCases.read("shared/images/ui/tools.json").getJSONArray("tools").let { array ->
        (0 until array.length()).map { array.getJSONObject(it) }
    }

    @Test fun toolRegistryMatchesSharedJson() {
        assertEquals(rows.map { it.getString("id") }, ImagesTools.all.map { it.id })
        assertEquals(rows.map { it.getString("label") }, ImagesTools.all.map { it.label })
    }

    @Test fun everyToolHasADistinctIcon() {
        val names = ImagesTools.all.map { toolIconName(it.id) }
        assertEquals(names.distinct(), names)
        assertEquals(rows.map { it.getString("android") }, names)
    }

    private val blends = SlidesSharedCases.read("shared/images/ui/blend-modes.json").getJSONArray("modes").let { array ->
        (0 until array.length()).map { array.getJSONObject(it) }
    }

    @Test fun blendModesMatchSharedJson() {
        assertEquals(blends.map { it.getString("title") }, ImagesBlendModes.all.map { it.title })
        assertEquals(blends.map { it.getString("layer") }, ImagesBlendModes.all.map { it.layer })
        assertEquals(blends.map { if (it.isNull("brush")) null else it.getString("brush") }, ImagesBlendModes.all.map { it.brush })
    }

    /** A group's Blend menu starts with Pass Through (its default), so a group can go back to it; other layers never get it. */
    @Test fun groupBlendOffersPassThrough() {
        val group = ImagesBlendModes.menu(group = true)
        assertEquals("Pass Through", group.first().layer)
        assertEquals(com.usesenko.app.R.string.images_blend_pass_through, group.first().titleRes)
        assertNull(group.first().brush)
        assertEquals(ImagesBlendModes.all, group.drop(1))
        assertEquals(ImagesBlendModes.all, ImagesBlendModes.menu(group = false))
        assertTrue(ImagesBlendModes.menu(group = false).none { it.layer == "Pass Through" })
        // The shared settable list stays as it is (blend-modes.json): Pass Through is a group's only.
        assertNull(ImagesBlendModes.forLayer("Pass Through"))
    }

    @Test fun brushBlendsAreTheSevenEngineModes() {
        assertEquals(listOf("normal", "multiply", "screen", "overlay", "darken", "lighten", "difference"),
            ImagesBlendModes.all.mapNotNull { it.brush })
    }

    private val commandRows = SlidesSharedCases.read("shared/images/ui/command-labels.json").getJSONObject("commands")

    private fun JSONObject.doubleOrNull(key: String) = if (has(key)) getDouble(key) else null

    @Test fun commandLabelsJsonIsWellFormed() {
        assertTrue(commandRows.length() > 100)
        commandRows.keys().forEach { id ->
            val row = commandRows.getJSONObject(id)
            assertTrue(id, id.startsWith("image.adjustments.") || id.startsWith("filter."))
            assertTrue(id, row.getString("title").isNotBlank())
            val params = row.getJSONObject("params")
            params.keys().forEach { name ->
                val spec = params.getJSONObject(name)
                assertTrue("$id.$name", spec.getString("label").isNotBlank())
                val min = spec.doubleOrNull("min"); val max = spec.doubleOrNull("max"); val step = spec.doubleOrNull("step")
                assertEquals("$id.$name needs min, max and step together", min == null, max == null)
                assertEquals("$id.$name needs min, max and step together", min == null, step == null)
                if (min != null && max != null && step != null) {
                    assertTrue("$id.$name min < max", min < max)
                    assertTrue("$id.$name step > 0", step > 0)
                }
            }
        }
    }

    @Test fun commandLabelsMatchSharedJson() {
        assertEquals(commandRows.keys().asSequence().toSet(), ImagesCommandLabels.commands.keys)
        commandRows.keys().forEach { id ->
            val row = commandRows.getJSONObject(id)
            val entry = ImagesCommandLabels.commands.getValue(id)
            assertEquals(id, row.getString("title"), entry.title)
            val params = row.getJSONObject("params")
            assertEquals(id, params.keys().asSequence().toSet(), entry.params.keys)
            params.keys().forEach { name ->
                val spec = params.getJSONObject(name); val param = entry.params.getValue(name)
                assertEquals("$id.$name", spec.getString("label"), param.label)
                assertEquals("$id.$name min", spec.doubleOrNull("min"), param.min)
                assertEquals("$id.$name max", spec.doubleOrNull("max"), param.max)
                assertEquals("$id.$name step", spec.doubleOrNull("step"), param.step)
                assertEquals("$id.$name unit", if (spec.has("unit")) spec.getString("unit") else null, param.unit)
            }
        }
    }

    /** Every mirrored English string is the value of its resource, so Task 8 translates the same text the JSON holds. */
    @Test fun commandLabelResourcesHoldTheEnglishText() {
        var dir: File? = File("").absoluteFile
        var xml: File? = null
        while (dir != null && xml == null) {
            xml = File(dir, "src/android/app/src/main/res/values/images_strings.xml").takeIf { it.isFile }
                ?: File(dir, "src/main/res/values/images_strings.xml").takeIf { it.isFile }
            dir = dir.parentFile
        }
        val values = Regex("""<string name="([a-z0-9_]+)">(.*?)</string>""").findAll(xml!!.readText()).associate {
            it.groupValues[1] to it.groupValues[2].replace("\\'", "'").replace("&amp;", "&").replace("&lt;", "<")
        }
        val names = R.string::class.java.fields.associate { it.getInt(null) to it.name }
        ImagesCommandLabels.commands.forEach { (id, entry) ->
            assertEquals(id, entry.title, values[names.getValue(entry.titleRes)])
            entry.params.forEach { (name, param) -> assertEquals("$id.$name", param.label, values[names.getValue(param.labelRes)]) }
        }
    }

    /**
     * History rows: every engine step label Photos emits has a display title (src/shared/images/ui/history-labels.json, which
     * iOS mirrors too); an agent batch ("Senko Edit", the agents' contract) shows as Senko's own step. iOS twin:
     * ImagesChromeTests.testHistoryLabelsMatchSharedJSON.
     */
    @Test fun historyLabelsMatchSharedJson() {
        val labels = SlidesSharedCases.read("shared/images/ui/history-labels.json").getJSONObject("labels")
        assertTrue(labels.length() > 150)
        assertEquals(labels.keys().asSequence().toSet(), ImagesHistoryLabels.all.keys)
        labels.keys().forEach { engine ->
            val row = labels.getJSONObject(engine)
            assertEquals(engine, row.getString("title"), ImagesHistoryLabels.all.getValue(engine).title)
            assertEquals(engine, row.getBoolean("senko"), ImagesHistoryLabels.all.getValue(engine).senko)
        }
        assertEquals(listOf("Senko Edit"), ImagesHistoryLabels.all.filter { it.value.senko }.keys.toList())
        assertEquals("Senko edit", ImagesHistoryLabels.all.getValue("Senko Edit").title)
        assertEquals("Brightness and contrast", ImagesHistoryLabels.all.getValue("Brightness/Contrast").title)
        assertNull(ImagesHistoryLabels.all["A Future Step"])

        // Oldest first, the current step last of the past; the redo steps (next first) below it.
        val rows = ImagesHistoryLabels.rows(listOf("Open", "Fill", "Senko Edit"), listOf("Invert", "A Future Step"))
        assertEquals(listOf(0, 1, 2, 3, 4), rows.map { it.index })
        val past = ImagesHistoryState.PAST; val redo = ImagesHistoryState.REDO
        assertEquals(listOf(past, past, ImagesHistoryState.CURRENT, redo, redo), rows.map { it.state })
        assertEquals(listOf("Open", "Fill", "Senko edit", "Invert", null), rows.map { it.title })
        assertEquals(listOf(false, false, true, false, false), rows.map { it.senko })
        assertEquals("An unknown label shows verbatim", "A Future Step", rows[4].label)
        assertEquals("images.history.row.3", rows[3].tag)
    }

    /** Each history title's resource holds its English text, so the 16 locales translate the words the JSON holds. */
    @Test fun historyTitleResourcesHoldTheEnglishText() {
        var dir: File? = File("").absoluteFile
        var xml: File? = null
        while (dir != null && xml == null) {
            xml = File(dir, "src/android/app/src/main/res/values/images_strings.xml").takeIf { it.isFile }
                ?: File(dir, "src/main/res/values/images_strings.xml").takeIf { it.isFile }
            dir = dir.parentFile
        }
        val values = Regex("""<string name="([a-z0-9_]+)"[^>]*>(.*?)</string>""").findAll(xml!!.readText()).associate {
            it.groupValues[1] to it.groupValues[2].replace("\\'", "'").replace("&amp;", "&").replace("&lt;", "<")
        }
        val names = R.string::class.java.fields.associate { it.getInt(null) to it.name }
        ImagesHistoryLabels.all.forEach { (engine, entry) -> assertEquals(engine, entry.title, values[names.getValue(entry.titleRes)]) }
    }

    @Test fun parameterControlKinds() {
        val fields = ImagesParameter.fields("""{"radius":0..1000=1,"flag":bool=true,"points":json,"mode":"a|b","seed":number=0,"note":text}""")
        val controls = fields.map { it.control("filter.blur.gaussianBlur") }
        assertTrue(controls[0] is ImagesParameterControl.Slider)
        assertEquals(ImagesParameterControl.Toggle, controls[1])
        assertEquals(ImagesParameterControl.Advanced, controls[2])
        assertEquals(ImagesParameterControl.Choice(listOf("a", "b")), controls[3])
        assertEquals(ImagesParameterControl.Number, controls[4])
        assertEquals(ImagesParameterControl.Text, controls[5])
        // Without a curated range there is no slider.
        assertEquals(ImagesParameterControl.Number, fields[0].control("layer.unknown"))
        assertEquals(1.0, fields[0].defaultNumber)
        assertEquals(true, fields[1].defaultBool)
        assertNull(fields[4].defaultNumber)
    }

    @Test fun sliderTextSnapsToTheStepAndKeepsUnits() {
        val range = 0.1..1000.0
        assertEquals("1.1", sliderText(1.13, range, 0.1))
        assertEquals("12", sliderText(12.0, 0.0..100.0, 1.0))
        assertEquals("50%", sliderValueText(50.0, "%"))
        assertEquals("8 px", sliderValueText(8.0, "px"))
        assertEquals("0.25", sliderValueText(0.25, ""))
        assertEquals("Max Size", ImagesCommandLabels.label("layer.unknown", "maxSize"))
        assertNull(ImagesCommandLabels.range("layer.unknown", "maxSize"))
    }

    @Test fun searchFindsCuratedTitlesLocalizedAndEnglish() {
        val id = "image.adjustments.brightnessContrast"
        assertTrue(ImagesCommandLabels.matches("brightness and", id, "Brightness/Contrast..."))
        assertTrue(ImagesCommandLabels.matches("helligkeit", id, "Brightness/Contrast...", localized = "Helligkeit und Kontrast"))
        assertTrue(ImagesCommandLabels.matches("CONTRAST", id, "Brightness/Contrast..."))
        assertTrue(ImagesCommandLabels.matches("", id, "x"))
        org.junit.Assert.assertFalse(ImagesCommandLabels.matches("sepia", id, "Brightness/Contrast..."))
    }

    @Test fun sliderRangesAreUsableOnAPhone() {
        // A slider needs at least 10 steps and, for blur-like radii, a reachable span.
        ImagesCommandLabels.commands.forEach { (id, entry) -> entry.params.forEach { (name, p) ->
            val min = p.min; val max = p.max; val step = p.step
            if (min != null && max != null && step != null && step < 1.0) assertTrue("$id.$name", (max - min) / step >= 10)
            if (min != null && max != null && p.unit == "px") assertTrue("$id.$name px span", max - min <= 500)
        } }
        assertNull(ImagesCommandLabels.range("filter.other.custom", "scale"))
        assertEquals(0.01, ImagesCommandLabels.commands.getValue("filter.other.colorToAlpha").params.getValue("opacityThreshold").step)
    }

    /** iOS twin: ImagesChromeTests.testZoomMenuStepsAndClamp. */
    @Test fun zoomMenuStepsAndClamp() {
        val z = com.usesenko.app.images.ui.ImagesCanvasZoom
        assertEquals(1.5f, z.zoom(ZoomStep.IN, 1f), 1e-6f)
        assertEquals(1f / 1.5f, z.zoom(ZoomStep.OUT, 1f), 1e-6f)
        assertEquals(16f, z.zoom(ZoomStep.IN, 12f), 0f)
        assertEquals(16f, z.zoom(ZoomStep.IN, 16f), 0f)
        assertEquals(0.25f, z.zoom(ZoomStep.OUT, 0.3f), 0f)
        assertEquals(0.25f, z.zoom(ZoomStep.OUT, 0.25f), 0f)
        assertEquals(1f, z.zoom(ZoomStep.FIT, 5f, fitScale = 0.3f), 0f)
        assertEquals(4f, z.zoom(ZoomStep.PERCENT_200, 1f, fitScale = 0.5f), 1e-6f)
        assertEquals(4f, z.zoom(ZoomStep.PERCENT_100, 3f, fitScale = 0.25f), 1e-6f)
        assertEquals(0.25f, z.zoom(ZoomStep.PERCENT_50, 1f, fitScale = 2f), 1e-6f)
        assertEquals(16f, z.zoom(ZoomStep.PERCENT_200, 1f, fitScale = 0.05f), 0f)
        assertEquals(0.25f, z.zoom(ZoomStep.PERCENT_50, 1f, fitScale = 4f), 0f)
        assertEquals(16f, z.clamp(40f), 0f)
        assertEquals("200%", z.percent(4f, 0.5f, java.util.Locale.US))
        assertEquals("33%", z.percent(1f, 0.333f, java.util.Locale.US))
        // French separates the sign: the locale's format, not a hard-coded "%".
        val french = z.percent(4f, 0.5f, java.util.Locale.FRANCE)
        assertTrue(french, french.startsWith("200") && french.endsWith("%") && french != "200%")
        assertEquals(listOf("images.zoom.fit", "images.zoom.50", "images.zoom.100", "images.zoom.200", "images.zoom.out", "images.zoom.in"),
            ZoomStep.entries.map { it.tag })
        assertEquals(listOf(ZoomStep.FIT, ZoomStep.PERCENT_50, ZoomStep.PERCENT_100, ZoomStep.PERCENT_200), z.presets)
        // Focal pinch: the point under the fingers stays put (Slides' focalShift).
        val (dx, dy) = z.focalShift(100f, -40f, from = 1f, to = 2f)
        assertEquals(-100f, dx, 1e-4f); assertEquals(40f, dy, 1e-4f)
        assertEquals(0f to 0f, z.focalShift(10f, 10f, from = 0f, to = 2f))
        // 16x is reachable by pinching too.
        assertEquals(16f, z.clamp(12f * 1.5f), 0f)
    }

    /** Double tap fits only where a tap doesn't edit (iOS ruling): never with paint, select, paths, text, move, or the eyedropper armed. */
    @Test fun doubleTapFitsOnlyWhereATapDoesNotEdit() {
        val z = com.usesenko.app.images.ui.ImagesCanvasZoom
        for (inspector in listOf(Panel.PAINT, Panel.SELECTION, Panel.PATHS, Panel.TEXT, Panel.MOVE)) assertEquals(inspector.name, false, z.doubleTapFits(inspector, sampling = false))
        for (inspector in listOf(Panel.NONE, Panel.LAYERS, Panel.ADJUST, Panel.EFFECTS, Panel.CHANNELS, Panel.COMMANDS)) {
            assertEquals(inspector.name, true, z.doubleTapFits(inspector, sampling = false))
            assertEquals(inspector.name, false, z.doubleTapFits(inspector, sampling = true))
        }
    }

    /**
     * Palm rejection, Slides' Android rule (iOS twin: testPencilOnlyPolicy): the canvas makes its first-down, palm,
     * replace and cancel decisions with [com.usesenko.app.images.ui.ImagesCanvasInput.start] and its pans with panPointers.
     */
    @Test fun stylusPolicy() {
        val i = com.usesenko.app.images.ui.ImagesCanvasInput
        val finger = com.usesenko.app.decks.office.SlideCanvas.Pointer.FINGER
        val stylus = com.usesenko.app.decks.office.SlideCanvas.Pointer.STYLUS
        // First down: a finger edits too (no sticky stylus-only mode), as does the stylus.
        assertEquals(StartRule.TRACK, i.start(null, finger, 1))
        assertEquals(StartRule.TRACK, i.start(null, stylus, 1))
        // Stylus down, then a finger: a palm, ignored (one or several).
        assertEquals(StartRule.IGNORE, i.start(stylus, finger, 1))
        assertEquals(StartRule.IGNORE, i.start(stylus, finger, 2))
        // A finger's stroke, then the stylus: it ends the finger's stroke uncommitted and draws.
        assertEquals(StartRule.REPLACE, i.start(finger, stylus, 1))
        // A second finger cancels the edit (a pinch); so does a second stylus.
        assertEquals(StartRule.CANCEL, i.start(finger, finger, 2))
        assertEquals(StartRule.CANCEL, i.start(stylus, stylus, 2))
        assertEquals(StartRule.CANCEL, i.start(null, finger, 2))
        // Nothing pans while the stylus draws, not even a palm.
        val pen = 3L; val palm = 7L
        assertEquals(emptyList<Long>(), i.panPointers(listOf(pen to stylus, palm to finger), setOf(palm), stylusDrawing = true))
        // Palm resting across strokes: the stylus lifted, the palm stays a palm (it doesn't pan) and the next stylus stroke
        // starts, the palm not counted.
        assertEquals(emptyList<Long>(), i.panPointers(listOf(palm to finger), setOf(palm), stylusDrawing = false))
        assertEquals(StartRule.TRACK, i.start(null, stylus, 1))
        assertEquals(StartRule.IGNORE, i.start(stylus, finger, 1))
        // A tool that doesn't edit: fingers and a stylus that isn't drawing pan and pinch.
        assertEquals(listOf(1L, 2L), i.panPointers(listOf(1L to finger, 2L to stylus), emptySet(), stylusDrawing = false))
        assertEquals(stylus, i.pointer(androidx.compose.ui.input.pointer.PointerType.Eraser))
        assertEquals(finger, i.pointer(androidx.compose.ui.input.pointer.PointerType.Mouse))
    }

    /** iOS twin: ImagesChromeTests.testWideOnlyToolsHiddenOnCompact. Erase is a wide-layout tool; Move opens its own canvas tool. */
    @Test fun wideOnlyToolsHiddenOnCompact() {
        assertEquals(rows.map { it.getBoolean("wideOnly") }, ImagesTools.all.map { it.wideOnly })
        assertEquals(rows.map { it.getBoolean("phoneOnly") }, ImagesTools.all.map { it.phoneOnly })
        val compact = ImagesTools.visible(compact = true).map { it.id }
        assertTrue("erase" !in compact)
        assertEquals(ImagesTools.all.filterNot { it.wideOnly }.map { it.id }, compact)
        assertEquals(ImagesTools.all.filterNot { it.phoneOnly }, ImagesTools.visible(compact = false))
        assertEquals(Panel.MOVE, ImagesTools.all.first { it.id == "move" }.inspector)
    }

    /** Two layers (A at 4–20 active, the locked Background under it) and a mask target: what Move may pick, move and show. */
    private fun moveState(locked: Boolean = false, pending: ImagesPendingTransform? = null, hidden: Boolean = false, key: String = "") = ImagesState(
        document = JSONObject("""{"activeLayer":2,"layers":[{"id":2,"name":"Layer 1","kind":"Pixel"},{"id":1,"name":"Background","kind":"Pixel"}],
            "transformTargets":[{"key":"layer:2","label":"Layer 1","kind":"pixels","layer":2,"bounds":[4,4,20,20]},
                                {"key":"mask:2","label":"Layer 1 Mask","kind":"mask","layer":2,"bounds":[0,0,64,64]}],
            "layerBounds":[{"id":2,"bounds":[4,4,20,20],"locked":$locked,"background":false},{"id":1,"bounds":[0,0,64,64],"locked":false,"background":true}]}"""),
        pending = pending, moveHandlesHidden = hidden, transformKey = key)

    @Test fun moveLockPickableAndBoxFollowTheDocument() {
        val open = moveState()
        val bounds = open.layerBounds()
        assertEquals(listOf(2L, 1L), bounds.map { it.id })
        assertEquals(ImagesRect(4.0, 4.0, 16.0, 16.0), bounds[0].rect)
        assertTrue(bounds[0].pickable)
        assertTrue("Auto-Select never picks the Background", !bounds[1].pickable)
        assertEquals(1L, open.layerBounds().firstOrNull { it.rect.contains(30.0, 30.0) }?.id)
        assertNull(open.pickableAt(30.0, 30.0))
        assertEquals(2L, open.pickableAt(10.0, 10.0)?.id)
        assertTrue(!open.moveLocked() && open.canTransform() && open.moveHandlesShown())
        assertTrue(!moveState(hidden = true).moveHandlesShown())
        val target = checkNotNull(open.transformTarget())
        assertEquals(ImagesRect(4.0, 4.0, 16.0, 16.0), target.rect)
        assertTrue(open.resamples(target))
        assertEquals(target.rect to 0.0, open.moveBox(target))
        // Locked in place: no handles, no transforms.
        val locked = moveState(locked = true)
        assertTrue(locked.moveLocked() && !locked.canTransform() && !locked.moveHandlesShown())
        assertNull(locked.pickableAt(10.0, 10.0))
        // The mask is never locked by the layer's position lock (as iOS: only the layer's pixels are).
        assertTrue(!moveState(locked = true, key = "mask:2").moveLocked())
        // An open transform for the target is the box shown.
        val pending = ImagesPendingTransform(target, ImagesRect(4.0, 4.0, 32.0, 32.0), 15.0, target.rect)
        assertEquals(pending.rect to 15.0, moveState(pending = pending).moveBox(target))
        assertEquals(ImagesCanvasGeometry.matrix(target.rect, pending.rect, 15.0), pending.matrix)
        val mask = checkNotNull(moveState(key = "mask:2").transformTarget())
        assertEquals(mask.rect to 0.0, moveState(pending = pending, key = "mask:2").moveBox(mask))
    }

    @Test fun movePositionDraftParsesKeepsProportionsAndSaves() {
        val d = com.usesenko.app.images.ui.ImagesMovePositionDraft
        val draft = d.of("layer:2", ImagesRect(4.0, 4.0, 16.0, 8.0), 0.0)
        assertEquals(listOf("4", "4", "16", "8", "0"), listOf(draft.x, draft.y, draft.width, draft.height, draft.angle))
        assertEquals("16 wide keeps 2:1", "12", draft.setWidth("24").height)
        assertEquals("6", draft.setHeight("3").width)
        assertEquals("8", draft.withLocked(false).setWidth("24").height)
        assertEquals(ImagesRect(4.0, 4.0, 24.0, 12.0) to 0.0, draft.setWidth("24").values)
        assertEquals("A comma decimal is read", ImagesRect(4.5, 4.0, 16.0, 8.0) to 0.0, draft.copy(x = "4,5").values)
        assertNull("Under 1 px is refused", draft.copy(width = "0.5").values)
        assertNull(draft.copy(angle = "x").values)
        assertEquals("12.3", d.text(12.34)); assertEquals("12", d.text(12.0))
        // The target picked in the dialog is its own until Apply.
        val other = draft.withTarget("mask:2", ImagesRect(0.0, 0.0, 64.0, 64.0), 0.0)
        assertEquals("mask:2", other.targetKey); assertEquals("64", other.width)
        val scope = androidx.compose.runtime.saveable.SaverScope { true }
        assertEquals(other, d.Saver.restore(with(d.Saver) { scope.save(other) }!!))
    }

    /** Wide rail: Erase opens Paint erasing, Brush paints again, each switching the open panel's mode; only the one in use is chosen. */
    @Test fun eraseAndBrushTilesSwitchTheModeAndOnlyTheChosenOneIsSelected() {
        val brush = ImagesTools.all.first { it.id == "paint" }; val erase = ImagesTools.all.first { it.id == "erase" }
        // Erase from nothing: Paint, erasing.
        var pick = ImagesTools.press(erase, Panel.NONE, erasing = false, compact = false)
        assertEquals(ImagesTools.Pick(Panel.PAINT, true), pick)
        assertTrue(ImagesTools.selected(erase, pick.inspector, pick.erasing, compact = false))
        assertFalse(ImagesTools.selected(brush, pick.inspector, pick.erasing, compact = false))
        // Brush while Erase is open: still Paint, painting (not closed).
        pick = ImagesTools.press(brush, pick.inspector, pick.erasing, compact = false)
        assertEquals(ImagesTools.Pick(Panel.PAINT, false), pick)
        assertTrue(ImagesTools.selected(brush, pick.inspector, pick.erasing, compact = false))
        assertFalse(ImagesTools.selected(erase, pick.inspector, pick.erasing, compact = false))
        // Erase while Brush is open switches the mode rather than closing.
        pick = ImagesTools.press(erase, pick.inspector, pick.erasing, compact = false)
        assertEquals(ImagesTools.Pick(Panel.PAINT, true), pick)
        // The chosen tile again closes the panel and keeps the mode.
        assertEquals(ImagesTools.Pick(Panel.NONE, true), ImagesTools.press(erase, pick.inspector, pick.erasing, compact = false))
        // Opening Brush from another panel on a wide layout paints.
        assertEquals(ImagesTools.Pick(Panel.PAINT, false), ImagesTools.press(brush, Panel.MOVE, erasing = true, compact = false))
        // Phone strip (no Erase tile): Brush is chosen in its own erase mode, and opening it keeps that mode.
        assertTrue(ImagesTools.selected(brush, Panel.PAINT, erasing = true, compact = true))
        assertEquals(ImagesTools.Pick(Panel.PAINT, true), ImagesTools.press(brush, Panel.NONE, erasing = true, compact = true))
        assertEquals(ImagesTools.Pick(Panel.NONE, true), ImagesTools.press(brush, Panel.PAINT, erasing = true, compact = true))
        // Other tools: only their panel, mode untouched.
        val move = ImagesTools.all.first { it.id == "move" }
        assertEquals(ImagesTools.Pick(Panel.MOVE, true), ImagesTools.press(move, Panel.PAINT, erasing = true, compact = false))
        assertTrue(ImagesTools.selected(move, Panel.MOVE, erasing = true, compact = false))
    }

    // Task 7 (iOS twin: ImagesChromeTests testCanvasColorsMatchSharedJSON, testBlankRule, testUniformSamples,
    // testSlotTakesTouchesOnlyWithoutACanvasTool, testSlotWidthFitsTheDocument).

    @Test fun canvasColorsMatchSharedJson() {
        val json = SlidesSharedCases.read("shared/images/ui/canvas-colors.json")
        val style = com.usesenko.app.images.ui.ImagesCanvasStyle
        for (key in listOf("pasteboard", "checkerA", "checkerB")) {
            val pair = json.getJSONObject(key)
            val light = pair.getString("light"); val dark = pair.getString("dark")
            assertEquals(key, listOf(light, dark), style.hex[key])
            assertEquals(key, androidx.compose.ui.graphics.Color(0xFF000000 or light.drop(1).toLong(16)), style.colors(dark = false).getValue(key))
            assertEquals(key, androidx.compose.ui.graphics.Color(0xFF000000 or dark.drop(1).toLong(16)), style.colors(dark = true).getValue(key))
        }
        assertEquals(setOf("pasteboard", "checkerA", "checkerB"), style.hex.keys)
        assertEquals(json.getDouble("square").toFloat(), style.SQUARE_DP)
        assertEquals(json.getDouble("thumbnailSquare").toFloat(), style.THUMBNAIL_SQUARE_DP)
        // The palette the canvas draws with is the same pair.
        val dark = style.palette(dark = true)
        assertEquals(style.colors(dark = true)["pasteboard"], dark.pasteboard)
        assertEquals(style.colors(dark = true)["checkerA"], dark.checkerA)
        assertEquals(style.colors(dark = true)["checkerB"], dark.checkerB)
    }

    @Test fun blankRule() {
        val rule = com.usesenko.app.images.ui.ImagesBlankRule
        assertTrue(rule.isBlank(1, canUndo = false, canRedo = false, uniform = true))
        assertFalse("two layers", rule.isBlank(2, canUndo = false, canRedo = false, uniform = true))
        assertFalse("no layer", rule.isBlank(0, canUndo = false, canRedo = false, uniform = true))
        assertFalse("undo", rule.isBlank(1, canUndo = true, canRedo = false, uniform = true))
        assertFalse("redo", rule.isBlank(1, canUndo = false, canRedo = true, uniform = true))
        assertFalse("a picture", rule.isBlank(1, canUndo = false, canRedo = false, uniform = false))
    }

    @Test fun uniformSamples() {
        val rule = com.usesenko.app.images.ui.ImagesBlankRule
        val flat = IntArray(64 * 64) { 0xFF336699.toInt() }
        assertTrue(rule.isUniform(flat, 64, 64))
        // (32, 32) is on the 16 x 16 sample grid.
        val dotted = flat.copyOf().also { it[32 * 64 + 32] = 0xFF336698.toInt() }
        assertFalse(rule.isUniform(dotted, 64, 64))
        // Off the grid nothing is sampled.
        val between = flat.copyOf().also { it[33 * 64 + 33] = 0xFF000000.toInt() }
        assertTrue(rule.isUniform(between, 64, 64))
        // Fully transparent pixels match whatever their RGB.
        val clear = IntArray(64 * 64) { (it * 7919) and 0x00FFFFFF }
        assertTrue(rule.isUniform(clear, 64, 64))
        val halfClear = clear.copyOf().also { it[32 * 64 + 32] = 0x01000000 }
        assertFalse(rule.isUniform(halfClear, 64, 64))
        // A short buffer or no size is not uniform; an image smaller than the grid samples what it has.
        assertFalse(rule.isUniform(IntArray(10), 64, 64))
        assertFalse(rule.isUniform(IntArray(0), 0, 0))
        assertTrue(rule.isUniform(IntArray(3 * 2) { 0xFFFFFFFF.toInt() }, 3, 2))
        val wide = IntArray(1000 * 3) { 0xFFFFFFFF.toInt() }.also { it[2 * 1000 + 15 * 1000 / 16] = 0 }
        assertFalse("x = i*w/16, y = j*h/16 (integer division)", rule.isUniform(wide, 1000, 3))
    }

    @Test fun slotTakesTouchesOnlyWithoutACanvasTool() {
        val rule = com.usesenko.app.images.ui.ImagesBlankRule
        val takes = listOf(Panel.NONE, Panel.ADJUST, Panel.EFFECTS, Panel.LAYERS, Panel.CHANNELS, Panel.COMMANDS)
        val doesNot = listOf(Panel.MOVE, Panel.SELECTION, Panel.CROP, Panel.PAINT, Panel.TEXT, Panel.PATHS)
        takes.forEach { assertTrue("$it", rule.slotTakesTouches(it)) }
        doesNot.forEach { assertFalse("$it", rule.slotTakesTouches(it)) }
        // Every panel is in one of the two lists: a new one has to be placed.
        assertEquals(Panel.entries.toSet(), takes.toSet() + doesNot.toSet())
    }

    @Test fun slotSizeFitsTheDocument() {
        val rule = com.usesenko.app.images.ui.ImagesBlankRule
        assertEquals(300f, rule.slotWidth(800f, 600f))
        assertEquals(176f, rule.slotWidth(200f, 200f))
        assertEquals(120f, rule.slotWidth(144f, 96f))
        assertNull("too narrow", rule.slotWidth(143f, 400f))
        assertNull("too low", rule.slotWidth(400f, 95f))
        assertFalse(rule.slotCompact(220f, 140f))
        assertTrue("narrower than 220", rule.slotCompact(219f, 400f))
        assertTrue("lower than 140", rule.slotCompact(400f, 139f))
    }

    @Test fun canvasBarArrangement() {
        val r = com.usesenko.app.images.ui.ImagesCanvasBarRules
        assertEquals(A.ROW, r.arrangement(393f, largeFont = false))
        assertEquals(A.ROW, r.arrangement(466f, largeFont = false))
        assertEquals(A.ROW, r.arrangement(340f, largeFont = false))
        assertEquals(A.ROW_NO_NAME, r.arrangement(320f, largeFont = false))
        assertEquals(A.STACKED, r.arrangement(393f, largeFont = true))
        assertEquals(A.STACKED, r.arrangement(320f, largeFont = true))
        // Stacked (large text) drops the name too: the chip is its thumbnail and chevron (its description still names the layer).
        assertTrue(A.ROW.showsName); assertFalse(A.ROW_NO_NAME.showsName); assertFalse(A.STACKED.showsName)
        assertEquals(48f, r.HEIGHT_DP)
    }

    /** The wide bar keeps the percentage and Fit at any width; the slider, then Zoom out/in as buttons, need room. */
    @Test fun wideBarArrangement() {
        val r = com.usesenko.app.images.ui.ImagesCanvasBarRules
        assertEquals(W.FULL, r.wideArrangement(804f))
        assertEquals(W.FULL, r.wideArrangement(420f))
        assertEquals(W.NO_SLIDER, r.wideArrangement(324f))
        assertEquals(W.MINIMAL, r.wideArrangement(279f))
    }

    /** The percentage toggles Fit and 100% (one image pixel per dp). */
    @Test fun percentTapTogglesFitAndActualPixels() {
        val r = com.usesenko.app.images.ui.ImagesCanvasBarRules
        assertEquals(2f, r.percentTap(1f, 0f, 0f, fitScale = 0.5f), 1e-6f)
        assertEquals(1f, r.percentTap(2f, 0f, 0f, fitScale = 0.5f))
        assertEquals(1f, r.percentTap(1f, 12f, 0f, fitScale = 0.5f))
        assertEquals(1f, r.percentTap(1f, 0f, -3f, fitScale = 0.5f))
        // A tiny fit still lands inside the zoom range.
        assertEquals(com.usesenko.app.images.ui.ImagesCanvasZoom.MAX, r.percentTap(1f, 0f, 0f, fitScale = 0.01f))
    }

    @Test fun addPillFilledOnlyWhileBlank() {
        assertTrue(com.usesenko.app.images.ui.ImagesCanvasBarRules.addFilled(blank = true))
        assertFalse(com.usesenko.app.images.ui.ImagesCanvasBarRules.addFilled(blank = false))
    }

    /** No layer selected: the chip has no title of its own and shows "Layers". */
    @Test fun chipTitleFallsBackToLayers() {
        val r = com.usesenko.app.images.ui.ImagesCanvasBarRules
        assertNull(r.chipTitle(null)); assertNull(r.chipTitle(""))
        assertEquals("Background", r.chipTitle("Background"))
    }

    /**
     * The + Add pill, the blank slot and the Layers + list the same items, in this order, from one definition; each has an
     * icon and a title, and the existing tags keep their names.
     */
    @Test fun addMenuIsOneDefinition() {
        val menu = com.usesenko.app.images.ui.ImagesAddMenu
        val kinds = com.usesenko.app.images.ui.imagesAdjustmentLayers.map { it.kind }
        val entries = menu.entries(kinds.map { "layer.newAdjustmentLayer.$it" }.toSet())
        assertEquals(listOf("images.addImage", "images.layers.add.layer", "images.layers.add.text", "images.layers.add.adjustment",
            "images.layers.add.group"), entries.map { it.tag })
        assertEquals(listOf("images.addImage.photos", "images.addImage.files"), entries[0].children.map { it.tag })
        assertEquals(listOf(AddAction.Photo, AddAction.File), entries[0].children.map { it.action })
        assertEquals(AddAction.Layer, entries[1].action)
        assertEquals(AddAction.Text, entries[2].action)
        assertEquals(kinds.map { "images.layers.add.$it" }, entries[3].children.map { it.tag })
        assertEquals(kinds.map { AddAction.Adjustment(it) }, entries[3].children.map { it.action })
        assertEquals(AddAction.Group, entries[4].action)
        val all = entries + entries.flatMap { it.children }
        all.forEach { assertTrue(it.tag, it.title != 0); assertTrue(it.tag, it.icon.name.isNotEmpty()) }
        assertEquals("one tag per item", all.size, all.map { it.tag }.toSet().size)
        // Only the adjustment layers the engine offers right now.
        assertEquals(listOf("images.layers.add.curves"), menu.entries(setOf("layer.newAdjustmentLayer.curves"))[3].children.map { it.tag })
    }

    /** Text enters the Text tool; the rest add what they name (perform's routing, without a model). */
    @Test fun addMenuActionsRoute() {
        val menu = com.usesenko.app.images.ui.ImagesAddMenu
        assertEquals("layer.new.layer", menu.command(AddAction.Layer))
        assertEquals("layer.new.group", menu.command(AddAction.Group))
        assertEquals("layer.newAdjustmentLayer.curves", menu.command(AddAction.Adjustment("curves")))
        assertNull(menu.command(AddAction.Text)); assertNull(menu.command(AddAction.Photo)); assertNull(menu.command(AddAction.File))
    }

    @Test fun noToolPaneLayerCountCountsNestedLayers() {
        val pane = com.usesenko.app.images.ui.ImagesNoToolPane
        val document = JSONObject("""{"activeLayer":3,"layers":[{"id":5,"name":"Group 1","kind":"Group","children":[
            {"id":3,"name":"Sky","kind":"Pixel"},{"id":4,"name":"Tone","kind":"Pixel"}]}]}""")
        assertEquals(3, pane.layerCount(document))
        assertEquals(0, pane.layerCount(null))
        assertEquals(1, pane.layerCount(JSONObject("""{"layers":[{"id":1,"kind":"Pixel"}]}""")))
    }

    /** The pane's Size row and the header's size are one formatter: the editor's "W × H px", in the locale's digits. */
    @Test fun sizeTextIsTheHeadersFormat() {
        val pane = com.usesenko.app.images.ui.ImagesNoToolPane
        val xml = generateSequence(File("").absoluteFile) { it.parentFile }.firstNotNullOf { dir ->
            listOf("src/android/app/src/main/res/values/strings_editor.xml", "src/main/res/values/strings_editor.xml").map { File(dir, it) }.firstOrNull { it.isFile }
        }
        val english = xml.readText()
            .let { Regex("<string name=\"editor_dimensions\">([^<]*)</string>").find(it)!!.groupValues[1] }
        assertEquals("3000 × 2000 px", pane.sizeText(english, 3000, 2000, java.util.Locale.US))
    }

    /** The four Add tiles: Photos, Files, Layer, Text in that order, each doing what the Add menu's item does (same action and icon). */
    @Test fun noToolPaneTilesUseTheAddMenu() {
        val tiles = com.usesenko.app.images.ui.ImagesNoToolPane.tiles
        assertEquals(listOf("images.properties.add.photos", "images.properties.add.files", "images.properties.add.layer", "images.properties.add.text"),
            tiles.map { it.tag })
        assertEquals(listOf(AddAction.Photo, AddAction.File, AddAction.Layer, AddAction.Text), tiles.map { it.action })
        fun flatten(entries: List<com.usesenko.app.images.ui.ImagesAddMenu.Entry>): List<com.usesenko.app.images.ui.ImagesAddMenu.Entry> =
            entries.flatMap { listOf(it) + flatten(it.children) }
        val menu = flatten(com.usesenko.app.images.ui.ImagesAddMenu.entries(emptySet()))
        val menuTags = menu.map { it.tag }.toSet()
        tiles.forEach { tile ->
            assertEquals(tile.tag, menu.first { it.action == tile.action }.icon.name, tile.icon.name)
            assertFalse("no tag shared with the Add menu", tile.tag in menuTags)
        }
    }

    /** With no tool open, the pane shows on the wide Properties and a fold's flat half; never on the phone, never with a tool. */
    @Test fun noToolPaneShowsOnWideAndTabletopOnly() {
        val pane = com.usesenko.app.images.ui.ImagesNoToolPane
        assertTrue(pane.shows(ImagesLayoutMode.WIDE, Panel.NONE))
        assertTrue(pane.shows(ImagesLayoutMode.TABLETOP, Panel.NONE))
        assertFalse(pane.shows(ImagesLayoutMode.COMPACT, Panel.NONE))
        assertFalse(pane.shows(ImagesLayoutMode.WIDE, Panel.PAINT))
        assertFalse(pane.shows(ImagesLayoutMode.TABLETOP, Panel.LAYERS))
    }
    // Task 10: list rows with category icons; the bar and the band

    private val commandIcons = SlidesSharedCases.read("shared/images/ui/command-icons.json")

    /** The command-icon table equals src/shared/images/ui/command-icons.json's `android` column (iOS reads the same file). */
    @Test fun commandIconsMatchSharedJson() {
        val icons = com.usesenko.app.images.ui.ImagesCommandIcons
        val categories = commandIcons.getJSONObject("categories")
        assertEquals(categories.keys().asSequence().toSet(), icons.categories.keys)
        categories.keys().forEach { group -> assertEquals(group, categories.getJSONObject(group).getString("android"), icons.categories[group]) }
        val fallback = commandIcons.getJSONObject("fallback")
        assertEquals(fallback.getJSONObject("filter").getString("android"), icons.FALLBACK_FILTER)
        assertEquals(fallback.getJSONObject("adjustment").getString("android"), icons.FALLBACK_ADJUSTMENT)
        assertEquals(fallback.getJSONObject("other").getString("android"), icons.FALLBACK_OTHER)
        // Every name is a Material icon the app draws (none falls through to a stand-in).
        (icons.categories.values + listOf(icons.FALLBACK_FILTER, icons.FALLBACK_ADJUSTMENT, icons.FALLBACK_OTHER)).forEach { name ->
            assertEquals(name, "Outlined.$name", icons.vector(name)?.name)
        }
    }

    /**
     * Every category of the shared table resolves to its own glyph through the catalog's key (its full menu path), not
     * to a family fallback. This only reads the table's own keys; whether every group the engine lists has an entry is
     * checked on the device against the registry (ImagesNativeTest.commandIconsCoverEveryCatalogGroupOfTheEngine).
     */
    @Test fun commandIconTableResolvesEveryGlyph() {
        val icons = com.usesenko.app.images.ui.ImagesCommandIcons
        val categories = commandIcons.getJSONObject("categories")
        assertTrue(categories.length() > 10)
        categories.keys().forEach { group ->
            val menu = group.split(" › ")
            assertEquals(group, icons.key(menu))
            assertEquals(group, icons.vector(categories.getJSONObject(group).getString("android"))?.name, icons.icon(menu, "filter.x.y").name)
        }
    }

    /** A group the table doesn't know takes its family's icon: Effects', Adjust's, or More's. */
    @Test fun commandIconFallsBackByFamily() {
        val icons = com.usesenko.app.images.ui.ImagesCommandIcons
        assertEquals("Outlined.${icons.FALLBACK_FILTER}", icons.icon(listOf("Nowhere"), "filter.x.y").name)
        assertEquals("Outlined.${icons.FALLBACK_ADJUSTMENT}", icons.icon(emptyList(), "image.adjustments.x").name)
        assertEquals("Outlined.${icons.FALLBACK_OTHER}", icons.icon(listOf("Nowhere", "At all"), "layer.x").name)
    }

    /** The catalog's groups: the menu path less what the panel already says, in the registry's order (iOS twin: the same cases). */
    @Test fun catalogGroupsDropTheImpliedMenu() {
        fun command(id: String, vararg menu: String) = JSONObject().put("id", id).put("label", id).put("menu", org.json.JSONArray(menu.toList()))
        val commands = listOf(command("filter.blur.a", "Filter", "Blur"), command("filter.noise.b", "Filter", "Noise"),
            command("filter.blur.c", "Filter", "Blur"), command("image.adjustments.d", "Image", "Adjustments"))
        val catalog = com.usesenko.app.images.ui.ImagesCommandCatalogRules
        val effects = catalog.groups(commands.filter { it.getString("id").startsWith("filter.") }, "filter.")
        assertEquals(listOf("Blur", "Noise"), effects.map { it.heading })
        assertEquals(listOf(listOf("filter.blur.a", "filter.blur.c"), listOf("filter.noise.b")), effects.map { g -> g.items.map { it.getString("id") } })
        assertEquals(listOf("Filter › Blur", "Filter › Noise", "Image › Adjustments"), catalog.groups(commands, "").map { it.heading })
        assertEquals(listOf(""), catalog.groups(commands.takeLast(1), "image.adjustments.").map { it.heading })
        assertEquals(listOf("Filter", "Blur"), catalog.menu(commands[0]))
    }

    /** As iOS: the engine's internal refusals (desktop file-system commands) are never listed; a fixable reason is. */
    @Test fun catalogLeavesOutCommandsThatCanNeverRun() {
        val catalog = com.usesenko.app.images.ui.ImagesCommandCatalogRules
        fun command(reason: String?) = JSONObject().put("id", "file.new").put("label", "New").put("enabled", reason == null)
            .put("disabledReason", reason ?: JSONObject.NULL)
        assertTrue(catalog.listable(command(null)))
        assertTrue(catalog.listable(command("no selection")))
        assertFalse(catalog.listable(command("Invalid or unsupported input: automation command `file.new` uses ambient filesystem paths")))
        assertFalse(catalog.listable(command("automation command is disabled")))
        assertEquals("No selection", catalog.displayReason(command("no selection")))
        assertEquals(null, catalog.displayReason(command(null)))
    }

    /** On a phone the bar under the canvas steps aside while Layers is open; wide and tabletop always show it. */
    @Test fun canvasBarHidesOnThePhoneWhileLayersIsOpen() {
        val r = com.usesenko.app.images.ui.ImagesCanvasBarRules
        assertFalse(r.shows(ImagesLayoutMode.COMPACT, Panel.LAYERS))
        assertTrue(r.shows(ImagesLayoutMode.COMPACT, Panel.NONE))
        assertTrue(r.shows(ImagesLayoutMode.COMPACT, Panel.PAINT))
        assertTrue(r.shows(ImagesLayoutMode.WIDE, Panel.LAYERS))
        assertTrue(r.shows(ImagesLayoutMode.TABLETOP, Panel.LAYERS))
    }

    /** The floating options bar's band is reserved only while that bar shows; Fit refits, any other zoom keeps its real scale. */
    @Test fun fitBandOnlyWhileTheOptionsBarShows() {
        val z = com.usesenko.app.images.ui.ImagesCanvasZoom
        assertTrue(com.usesenko.app.images.ui.hasOptions(Panel.PAINT, sampling = false, cropping = false))
        assertTrue(com.usesenko.app.images.ui.hasOptions(Panel.NONE, sampling = true, cropping = false))
        assertTrue(com.usesenko.app.images.ui.hasOptions(Panel.CROP, sampling = false, cropping = true))
        assertFalse(com.usesenko.app.images.ui.hasOptions(Panel.CROP, sampling = false, cropping = false))
        assertFalse(com.usesenko.app.images.ui.hasOptions(Panel.NONE, sampling = false, cropping = false))
        assertFalse(com.usesenko.app.images.ui.hasOptions(Panel.LAYERS, sampling = false, cropping = false))
        assertEquals(z.BAND_DP, z.bandDp(optionsShown = true))
        assertEquals(0f, z.bandDp(optionsShown = false))
        val without = z.fitScale(400f, 300f, 1000, 1000, band = 0f)
        val with = z.fitScale(400f, 300f, 1000, 1000, band = 72f)
        assertEquals(0.27f, without, 1e-6f)
        assertTrue(with < without)
        assertEquals(1f, z.keepScale(1f, fitted = true, from = with, to = without))
        assertEquals(2f * with, z.keepScale(2f, fitted = false, from = with, to = without) * without, 1e-5f)
        assertEquals(with, z.keepScale(1f, fitted = false, from = with, to = without) * without, 1e-5f)
        assertEquals(z.MAX, z.keepScale(16f, fitted = false, from = 1f, to = 0.5f))
    }

    /** New text and the brush start at a size that shows on the image: 48 pt and 24 px are hairlines on a phone photo. */
    @Test fun startSizesFollowTheImage() {
        val s = ImagesStartSizes
        assertEquals(48.0, s.textSize(64, 64, 72.0), 0.0)
        assertEquals(48.0, s.textSize(576, 800, null), 0.0)
        assertEquals(252.0, s.textSize(4032, 3024, 72.0), 0.0)
        // The engine draws a point as resolution / 72 pixels, so a 300 dpi file needs fewer points for the same height.
        assertEquals(60.0, s.textSize(4032, 3024, 300.0), 0.0)
        assertEquals(252.0, s.textSize(4032, 3024, 0.0), 0.0)
        assertEquals(300.0, s.textSizeLimit(400, 300, 72.0), 0.0)
        assertEquals(1512.0, s.textSizeLimit(4032, 3024, 72.0), 0.0)
        assertEquals(2016.0 to 1600.0, s.textAnchor(4032, 3024, 252.0, 72.0))
        assertEquals(24f, s.brushSize(64, 64))
        assertEquals(76f, s.brushSize(4032, 3024))
        assertEquals(500f, s.brushSize(30000, 30000))
    }

    /** A stroke on a layer with no pixels to paint brings a layer of its own; pixels, a mask and a channel take the paint. */
    @Test fun aStrokeGetsItsOwnLayerWhereThereAreNoPixels() {
        val p = ImagesPaintRules
        assertTrue(p.needsOwnLayer("Smart Object", hasMask = false, editsChannel = false))
        assertTrue(p.needsOwnLayer("Type", hasMask = false, editsChannel = false))
        assertFalse(p.needsOwnLayer("Pixel", hasMask = false, editsChannel = false))
        assertFalse(p.needsOwnLayer("Adjustment", hasMask = true, editsChannel = false))
        assertFalse(p.needsOwnLayer("Smart Object", hasMask = false, editsChannel = true))
        assertFalse(p.needsOwnLayer(null, hasMask = false, editsChannel = false))
        assertTrue(p.editsChannel(quickMask = true, target = "composite"))
        assertTrue(p.editsChannel(quickMask = false, target = "alpha"))
        assertFalse(p.editsChannel(quickMask = false, target = "layerMask"))
        assertFalse(p.editsChannel(quickMask = false, target = null))
    }

    /** An export says only what is news, and its file is named after the image. */
    @Test fun exportNotesAndFileName() {
        val flattened = "3 layer(s) flattened; layers, masks and blend modes are not kept"
        assertEquals(emptyList<String>(), ImagesExportRules.notes(listOf(flattened, "lossy compression"), "jpg"))
        assertEquals(listOf("alpha will be discarded"), ImagesExportRules.notes(listOf(flattened, "alpha will be discarded"), "jpg"))
        assertEquals(listOf(flattened), ImagesExportRules.notes(listOf(flattened), "tiff"))
        assertEquals("Summer trip.png", ImagesExportRules.fileName("Summer trip", "png"))
        assertEquals("a b c.jpg", ImagesExportRules.fileName(" a/b:c. ", "jpg"))
        assertEquals("Image.png", ImagesExportRules.fileName("///", "png"))
        assertEquals("Image.png", ImagesExportRules.fileName(null, "png"))
    }

    /** Crop offers the portrait ratios a phone photo is cut to, and ✓ keeps the pick on the new canvas. */
    @Test fun cropRatiosIncludePortraitAndAPickIsKept() {
        assertEquals(listOf("free", "original", "1x1", "4x3", "3x2", "16x9", "3x4", "2x3", "9x16"), ImagesCrop.aspects.map { it.key })
        assertNull(ImagesCrop.ratio("free", 3024, 4032))
        assertNull(ImagesCrop.ratio("5x7", 3024, 4032))
        assertEquals(0.75, ImagesCrop.ratio("original", 3024, 4032)!!, 0.0)
        assertEquals(9.0 / 16, ImagesCrop.ratio("9x16", 3024, 4032)!!, 0.0)
        // 3,428 × 1,928 is a pixel off 16:9: the frame is still the whole canvas, with nothing to apply.
        val kept = ImagesCrop.fresh(3428, 1928, "16x9")
        assertEquals("16x9", kept.aspectKey)
        assertEquals(16.0 / 9, kept.aspect!!, 0.0)
        assertEquals(ImagesRect(0.0, 0.0, 3428.0, 1928.0), kept.rect)
        assertFalse(ImagesCrop.canApply(kept, 3428, 1928))
        val unknown = ImagesCrop.fresh(100, 100, "5x7")
        assertEquals("free", unknown.aspectKey)
        assertNull(unknown.aspect)
    }

    /** A second import of one name is numbered, inside the title limit. */
    @Test fun importedTitlesAreToldApart() {
        assertEquals("Photo", ImagesStore.uniqueTitle("Photo", emptyList()))
        assertEquals("Photo 2", ImagesStore.uniqueTitle("Photo", listOf("Photo")))
        assertEquals("Photo 3", ImagesStore.uniqueTitle("Photo", listOf("Photo", "Photo 2", "Photo 4")))
        val long = "a".repeat(80)
        val numbered = ImagesStore.uniqueTitle(long, listOf(long))
        assertEquals(80, numbered.length)
        assertTrue(numbered.endsWith("a 2"))
    }
}
