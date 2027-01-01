package com.usesenko.app.videos

import android.app.Application
import android.graphics.Bitmap
import android.os.SystemClock
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextReplacement
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The wide inspector (V4, Android twin of VideosUITests' wide tests) through the real VideosScreen on a fixture (a matte
 * under a title): on any device, with the wide rule lowered to 300 dp (`VideosLayout.wideMinWidthOverride`), which the
 * tests raise past any screen to flip the editor to compact without a relaunch.
 */
@RunWith(AndroidJUnit4::class)
class VideoInspectorTest {
    @get:Rule val compose = createComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as Application
    private val store = ViewModelStore()
    private lateinit var model: VideosModel
    private lateinit var root: File
    private var clip = 0L

    private fun <T> main(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }
    private fun waitFor(seconds: Double, done: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + (seconds * 1000).toLong()
        while (!main(done)) {
            if (SystemClock.uptimeMillis() > deadline) return false
            Thread.sleep(20)
        }
        return true
    }
    /** Polls the UI tree (it waits for the composition between tries). */
    private fun poll(seconds: Double, done: () -> Boolean): Boolean {
        val deadline = SystemClock.uptimeMillis() + (seconds * 1000).toLong()
        while (true) {
            compose.waitForIdle()
            if (done()) return true
            if (SystemClock.uptimeMillis() > deadline) return false
            Thread.sleep(50)
        }
    }
    private fun idle() { compose.waitForIdle(); assertTrue(model.error ?: "busy", waitFor(20.0) { !model.busy }); compose.waitForIdle() }
    private fun count(tag: String) = compose.onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().size
    private fun exists(tag: String) = count(tag) > 0
    /** Nodes with [tag] in the merged tree (TalkBack's): a parked form has none. */
    private fun merged(tag: String) = compose.onAllNodes(hasTestTag(tag)).fetchSemanticsNodes().size
    /** The panel's header measures its buttons in more than one form; only the one it shows is in the merged tree. */
    private fun node(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = !tag.startsWith("studio.panel."))
    private fun bounds(tag: String): Rect = node(tag).fetchSemanticsNode().boundsInRoot
    private fun selected(tag: String) = compose.onNodeWithTag(tag).fetchSemanticsNode().config.getOrElse(SemanticsProperties.Selected) { false }
    private fun run(id: String, params: JSONObject) { main { model.run(id, params) }; idle() }
    /** Wide (the rule lowered to 300 dp) or compact (raised past any screen), on any device. */
    private fun wide(on: Boolean) { main { VideosLayout.wideMinWidthOverride = if (on) 300f else 100_000f }; idle() }
    /** Audio gain from the clip's Properties (wide has no context bar; its Volume chip lived there). */
    private fun openAudioGain() {
        node("videos.inspector.tab.properties").performClick(); idle()
        assertTrue("the clip's Properties", poll(5.0) { exists("videos.clip.audioGain") })
        node("videos.clip.audioGain").performScrollTo().performClick(); idle()
    }
    private fun inside(inner: Rect, outer: Rect) = inner.left >= outer.left - 0.5f && inner.right <= outer.right + 0.5f && inner.top >= outer.top - 0.5f && inner.bottom <= outer.bottom + 0.5f

    @Before fun setUp() {
        root = videoFixture(app, "Inspector fixture", 12, width = 1280, height = 720, matteSeconds = 6)
        model = main { ViewModelProvider(store, ViewModelProvider.AndroidViewModelFactory.getInstance(app))[VideosModel::class.java] }
        main { model.open(VideoProject(root, "Inspector fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(20.0) { model.open && !model.busy })
        main { VideosLayout.wideMinWidthOverride = 300f }
        compose.setContent { SenkoTheme(darkTheme = false) { Box(Modifier.fillMaxSize()) { VideosScreen(onClose = {}, model = model) } } }
        idle()
        clip = main { model.sequence.optJSONArray("video")!!.optJSONObject(0)!!.optJSONArray("items")!!.optJSONObject(0)!!.getLong("clip") }
        run("timeline.select", JSONObject().put("clips", JSONArray().put(clip)))
        assertTrue("wide shows the inspector", poll(10.0) { exists("videos.inspector") })
    }

    @After fun tearDown() {
        main { VideosLayout.wideMinWidthOverride = null; model.endSampling() }
        waitFor(10.0) { !model.busy }
        main { model.close() }
        waitFor(10.0) { !model.open && !model.busy }
        main { store.clear() }
        root.deleteRecursively()
    }

    /** One screenshot to /data/local/tmp/videos-shots (`videosShotPrefix` names it), as the other device suites. */
    private fun shot(name: String) {
        compose.waitForIdle(); Thread.sleep(400)
        val dir = File(app.getExternalFilesDir(null), "shots").apply { mkdirs() }
        val file = File(dir, "${InstrumentationRegistry.getArguments().getString("videosShotPrefix").orEmpty()}$name.png")
        file.outputStream().use { instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, it) }
        android.os.ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand("cp ${file.path} /data/local/tmp/videos-shots/")).use { it.readBytes() }
    }

    /** Wide: Effects opens its form in the inspector's Properties beside the preview (no bottom panel), and the timeline's
     *  clips stay in view. */
    @Test fun wideFormOpensInInspector() {
        node("videos.tool.effects").assertIsEnabled().performClick(); idle()
        assertTrue("the form is in the inspector", poll(10.0) { exists("videos.form") })
        // In the inspector, not a bottom panel (which would span the editor's width down to its foot).
        assertTrue("panel ${bounds("videos.form")} inside the inspector ${bounds("videos.inspector")}", inside(bounds("videos.form"), bounds("videos.inspector")))
        assertTrue("a form selects Properties", selected("videos.inspector.tab.properties"))
        assertTrue("header ${bounds("studio.panel.cancel")} inside the inspector ${bounds("videos.inspector")}", inside(bounds("studio.panel.cancel"), bounds("videos.inspector")))
        assertTrue(exists("videos.form.effects.apply.effect"))
        val tile = bounds("videos.timeline.clip.$clip")
        assertTrue("the timeline stays in view: $tile", tile.height > 0 && tile.width > 0)
        shot("v4-wide-form-inspector")
    }

    /** Wide: Media lists the import and create actions, Properties the selected clip, History the steps (one current). */
    @Test fun wideInspectorTabsSwitch() {
        assertTrue("Properties first", selected("videos.inspector.tab.properties"))
        assertTrue("a 48 dp tab", bounds("videos.inspector.tab.media").height >= 47f * app.resources.displayMetrics.density)
        node("videos.inspector.tab.media").performClick(); idle()
        assertTrue(selected("videos.inspector.tab.media"))
        assertTrue("Media lists the imports", exists("videos.mediaColumn.photos"))
        node("videos.inspector.tab.properties").performClick(); idle()
        assertTrue(selected("videos.inspector.tab.properties"))
        assertTrue("Properties shows the selected clip", exists("videos.inspector.clip"))
        assertFalse(exists("videos.mediaColumn.photos"))
        node("videos.inspector.tab.history").performClick(); idle()
        assertTrue(selected("videos.inspector.tab.history"))
        assertTrue("History lists the steps", exists("videos.history.row.0"))
        val current = compose.onAllNodes(SemanticsMatcher("a current History row") { n ->
            n.config.getOrElse(SemanticsProperties.TestTag) { "" }.startsWith("videos.history.row.") && n.config.getOrElse(SemanticsProperties.Selected) { false }
        }).fetchSemanticsNodes().size
        assertEquals("one current step", 1, current)
        node("videos.editor.title").performClick()
        assertTrue("the Project menu", poll(5.0) { exists("videos.menu.settings") })
        assertFalse("no History in the menu in wide", exists("videos.menu.history"))
        instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK); idle()
        shot("v4-wide-inspector-history")
    }

    /** Every text TalkBack reads on [tag] (its merged node). */
    private fun texts(tag: String): String = compose.onNodeWithTag(tag).fetchSemanticsNode().config.let { config ->
        (config.getOrElse(SemanticsProperties.Text) { emptyList() }.map { it.text } + config.getOrElse(SemanticsProperties.ContentDescription) { emptyList() }).joinToString(" ")
    }
    private fun description(tag: String) = node(tag).fetchSemanticsNode().config.getOrElse(SemanticsProperties.ContentDescription) { emptyList() }.joinToString(" ")

    /** Wide: a new project (no clips) opens on Media, with Photos, Files and Record (48 dp or more) and the empty project
     *  media box; Properties shows the project. The automatic tab is applied once: the tab the person picks survives a
     *  fold and unfold (compact and back). iOS twin: testWideNewProjectOpensOnMedia. */
    @Test fun wideNewProjectOpensOnMedia() {
        main { model.close() }
        assertTrue(waitFor(10.0) { !model.open && !model.busy })
        main { model.create("Inspector new", "landscape", 30) }
        assertTrue(model.error ?: "create timed out", waitFor(20.0) { model.open && !model.busy })
        compose.waitForIdle()
        assertTrue("wide", poll(10.0) { exists("videos.inspector") })
        assertTrue("a new project opens on Media", poll(5.0) { selected("videos.inspector.tab.media") })
        for (id in listOf("photos", "files", "record")) {
            assertTrue(id, poll(5.0) { exists("videos.mediaColumn.$id") })
            assertTrue("$id: a 48 dp target", bounds("videos.mediaColumn.$id").height >= 48f * app.resources.displayMetrics.density - 0.5f)
            node("videos.mediaColumn.$id").assertIsEnabled()
        }
        assertEquals(app.getString(R.string.videos_speech_record), description("videos.mediaColumn.record"))
        assertEquals(app.getString(R.string.videos_media_from_photos), description("videos.mediaColumn.photos"))
        assertTrue("the empty box", exists("videos.mediaColumn.empty"))
        assertFalse("no empty message pane", exists("videos.inspector.empty"))
        shot("t9-wide-new-project-media")
        node("videos.inspector.tab.properties").performClick(); idle()
        assertTrue("the project's summary", poll(5.0) { exists("videos.inspector.project") })
        shot("t9-wide-new-project-properties")
        // A fold and unfold (compact, then wide again) keeps the tab the person picked; the rule is not applied again.
        wide(false)
        assertTrue(poll(10.0) { !exists("videos.inspector") })
        wide(true)
        assertTrue(poll(10.0) { exists("videos.inspector") })
        assertTrue("still Properties", selected("videos.inspector.tab.properties"))
        assertTrue(exists("videos.inspector.project"))
    }

    /** Wide, nothing selected: Properties shows the project (name, size, frame rate, length, and its settings, which open
     *  in place and close back to the summary); a clip selected shows its header (name, place), then Sound, Timing (the
     *  Speed slider, Speed options) and Effects, and Ask Senko. iOS twin: testWideInspectorProjectThenClipHeader. */
    @Test fun wideInspectorProjectThenClipHeader() {
        assertTrue("the fixture has clips: Properties", selected("videos.inspector.tab.properties"))
        run("timeline.select", JSONObject().put("clips", JSONArray()))
        assertTrue("nothing selected: the project's summary", poll(10.0) { exists("videos.inspector.project") })
        for (row in listOf("name", "size", "frameRate", "length")) assertTrue(row, exists("videos.inspector.project.$row"))
        assertTrue(texts("videos.inspector.project.size"), texts("videos.inspector.project.size").contains("1280 × 720"))
        assertTrue(texts("videos.inspector.project.frameRate"), texts("videos.inspector.project.frameRate").contains("24"))
        assertTrue(texts("videos.inspector.project.name"), texts("videos.inspector.project.name").contains("Inspector fixture"))
        shot("t9-wide-project-summary")
        node("videos.inspector.project.settings").performScrollTo().assertIsEnabled().performClick(); idle()
        assertTrue("the settings form in the inspector", poll(10.0) { exists("videos.form") })
        assertEquals("sequence.settings", main { model.selectedCommand?.optString("id") })
        assertTrue(inside(bounds("studio.panel.cancel"), bounds("videos.inspector")))
        node("studio.panel.cancel").performClick(); idle()
        assertTrue("closed: the summary again", poll(10.0) { exists("videos.inspector.project") })
        run("timeline.select", JSONObject().put("clips", JSONArray().put(clip)))
        assertTrue("the clip's header", poll(10.0) { exists("videos.clip.header") })
        // The place line carries left-to-right marks round its separators (Arabic digits keep start before end).
        val header = texts("videos.clip.header").replace("\u200E", "")
        assertTrue(header, header.contains("V1 · 00:00:00 – 00:06:00"))
        assertFalse(exists("videos.inspector.project"))
        for (tag in listOf("videos.clip.speed", "videos.clip.speedOptions", "videos.clip.trim", "videos.clip.audioGain", "videos.clip.addEffect", "videos.clip.askSenko")) {
            assertTrue(tag, exists(tag))
        }
        assertFalse("the matte has no sound: no Volume slider", exists("videos.clip.volume"))
        shot("t9-wide-clip-header")
        node("videos.clip.speedOptions").performScrollTo().performClick(); idle()
        assertTrue("Speed options opens the Speed form", poll(10.0) { main { model.selectedCommand?.optString("id") } == "clip.speedDuration" })
        node("studio.panel.cancel").performClick(); idle()
    }

    /** The Speed slider writes once on release: one `clip.speedDuration` (one History step), the clip's speed set, and the
     *  slider shows the project's value; one Undo takes it back. */
    @Test fun clipSpeedSliderWritesOneStep() {
        assertTrue(poll(10.0) { exists("videos.clip.speed") })
        val past = main { model.snapshot.optJSONObject("history")?.optJSONArray("past")?.length() ?: 0 }
        val settled = main { model.workSettled }
        // TalkBack's adjust (SetProgress then the finish), as a release would: 200 %.
        node("videos.clip.speed").performScrollTo().performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.SetProgress) { it(200f) }
        idle()
        assertTrue("the clip plays at 200 %: ${main { model.selected }}", waitFor(10.0) { !model.busy && kotlin.math.abs(kotlin.math.abs(model.selected?.optDouble("speed") ?: 0.0) - 2.0) < 0.01 })
        assertEquals("one History step", past + 1, main { model.snapshot.optJSONObject("history")?.optJSONArray("past")?.length() ?: 0 })
        assertTrue("the work settled", main { model.workSettled } > settled)
        val shown = node("videos.clip.speed").fetchSemanticsNode().config.getOrElse(SemanticsProperties.StateDescription) { "" }
        assertTrue(shown, shown.startsWith("200"))
        run("edit.undo", JSONObject())
        assertTrue("Undo: back to 100 %", waitFor(10.0) { kotlin.math.abs(kotlin.math.abs(model.selected?.optDouble("speed", 1.0) ?: 1.0) - 1.0) < 0.01 })
        assertTrue("the slider follows Undo", poll(5.0) { node("videos.clip.speed").fetchSemanticsNode().config.getOrElse(SemanticsProperties.StateDescription) { "" }.startsWith("100") })
    }

    /** A video clip with sound (the matte linked to a tone on A1, as a video with an audio track places): its Volume
     *  slider sets the LINKED SOUND's gain, with Linked Selection on and off (the engine follows a link only while it is
     *  on, so the write names the audio clip itself), one History step each; the value sticks and one Undo restores it. */
    @Test fun clipVolumeSliderSetsTheLinkedSound() {
        main { model.close() }
        assertTrue(waitFor(10.0) { !model.open && !model.busy })
        root.deleteRecursively()
        root = videoFixture(app, "Sound fixture", 12, width = 1280, height = 720, matteSeconds = 6, linkedTone = true)
        main { model.open(VideoProject(root, "Sound fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(30.0) { model.open && !model.busy })
        idle()
        fun v1() = main { model.sequence.optJSONArray("video")!!.optJSONObject(0)!!.optJSONArray("items")!!.optJSONObject(0)!! }
        fun a1Raw() = model.sequence.optJSONArray("audio")!!.optJSONObject(0)!!.optJSONArray("items")!!.optJSONObject(0)!!
        fun a1() = main { a1Raw() }
        assertFalse("the matte is linked to its sound: ${v1()}", v1().isNull("link"))
        assertEquals(v1().optString("link"), a1().optString("link"))
        run("timeline.select", JSONObject().put("clips", JSONArray().put(v1().getLong("clip"))))
        node("videos.inspector.tab.properties").performClick(); idle()
        assertTrue("the Volume slider", poll(10.0) { exists("videos.clip.volume") })
        fun shown() = node("videos.clip.volume").fetchSemanticsNode().config.getOrElse(SemanticsProperties.StateDescription) { "" }
        fun past() = main { model.snapshot.optJSONObject("history")?.optJSONArray("past")?.length() ?: 0 }
        for ((linked, db) in listOf(true to -12f, false to -18f)) {
            run("sequence.linkedSelection", JSONObject().put("on", linked))
            val before = past()
            node("videos.clip.volume").performScrollTo().performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.SetProgress) { it(db) }
            idle()
            assertTrue("linked selection $linked: the sound's gain is $db (${a1()})", waitFor(10.0) { !model.busy && kotlin.math.abs(a1Raw().optDouble("gainDb") - db) < 0.01 })
            assertEquals("one History step", before + 1, past())
            assertTrue("the value sticks: ${shown()}", poll(5.0) { shown().replace('−', '-').contains(db.toInt().toString()) })
            if (linked) shot("t9-clip-volume-linked")
            run("edit.undo", JSONObject())
            assertTrue("Undo restores the gain", waitFor(10.0) { kotlin.math.abs(a1Raw().optDouble("gainDb")) < 0.01 })
            assertTrue("and the slider: ${shown()}", poll(5.0) { shown().replace('−', '-').let { it.startsWith("0") || it.startsWith("-0") } })
        }
    }

    /** The Audio gain form on a video clip with sound, Linked Selection off and only the video selected: Apply sets the
     *  LINKED SOUND's gain (the form names the audio clip itself, as the Volume slider does), one History step. */
    @Test fun audioGainFormSetsTheLinkedSound() {
        main { model.close() }
        assertTrue(waitFor(10.0) { !model.open && !model.busy })
        root.deleteRecursively()
        root = videoFixture(app, "Sound fixture", 12, width = 1280, height = 720, matteSeconds = 6, linkedTone = true)
        main { model.open(VideoProject(root, "Sound fixture", root.lastModified(), 6.0, File(root, "thumbnail.png"))) }
        assertTrue(model.error ?: "open timed out", waitFor(30.0) { model.open && !model.busy })
        idle()
        fun a1Raw() = model.sequence.optJSONArray("audio")!!.optJSONObject(0)!!.optJSONArray("items")!!.optJSONObject(0)!!
        val v1 = main { model.sequence.optJSONArray("video")!!.optJSONObject(0)!!.optJSONArray("items")!!.optJSONObject(0)!!.getLong("clip") }
        run("sequence.linkedSelection", JSONObject().put("on", false))
        run("timeline.select", JSONObject().put("clips", JSONArray().put(v1)))
        assertEquals("only the video is selected", 1, main { model.sequence.optJSONArray("selection")!!.length() })
        val before = main { model.snapshot.optJSONObject("history")?.optJSONArray("past")?.length() ?: 0 }
        openAudioGain()
        assertTrue("the form", poll(10.0) { exists("videos.form") })
        val field = "videos.form.clip.audioGain.db.value"
        node(field).performScrollTo().performClick(); idle()
        node(field).performTextReplacement("-7"); idle()
        node("studio.panel.apply").performClick(); idle()
        assertTrue("the sound's gain is -7 (${main { a1Raw() }})", waitFor(10.0) { !model.busy && kotlin.math.abs(a1Raw().optDouble("gainDb") + 7) < 0.01 })
        assertEquals("one History step", before + 1, main { model.snapshot.optJSONObject("history")?.optJSONArray("past")?.length() ?: 0 })
    }

    /** Wide: the Media tool gives way to the inspector's Media tab. */
    @Test fun wideHasNoMediaTool() {
        assertTrue(exists("videos.inspector.tab.media"))
        assertFalse("no Media tool in wide", exists("videos.tool.media"))
        assertTrue(exists("videos.tool.clip") && exists("videos.tool.effects"))
        // The Clip tool shows the clip in Properties.
        node("videos.inspector.tab.history").performClick(); idle()
        node("videos.tool.clip").performClick(); idle()
        assertTrue(selected("videos.inspector.tab.properties"))
        assertTrue(exists("videos.inspector.clip"))
        assertTrue("Clip is shown selected", selected("videos.tool.clip"))
    }

    /** Audio gain open in the inspector with 6 typed (no Done), then the layout goes compact: the same form is up in the
     *  bottom panel and its field still reads 6; back to wide, it is inline again. */
    @Test fun formSurvivesWideToCompact() {
        openAudioGain()
        assertTrue("the form opens in the inspector", poll(10.0) { exists("videos.form") && exists("videos.inspector") })
        val field = "videos.form.clip.audioGain.db.value"
        node(field).performScrollTo().performClick(); idle()
        node(field).performTextReplacement("6"); idle()
        assertEquals("6", node(field).fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
        wide(false)
        assertTrue("compact: no inspector", poll(10.0) { !exists("videos.inspector") })
        assertTrue("the form is up in the bottom panel", poll(10.0) { exists("videos.form") && exists("studio.panel.cancel") })
        assertTrue("the typing survives: ${node(field).fetchSemanticsNode().config[SemanticsProperties.EditableText].text}",
            node(field).fetchSemanticsNode().config[SemanticsProperties.EditableText].text.startsWith("6"))
        node("studio.panel.apply").assertIsEnabled()
        shot("v4-form-wide-to-compact")
        wide(true)
        assertTrue(poll(10.0) { exists("videos.inspector") && exists("videos.form") })
        assertTrue(inside(bounds("studio.panel.cancel"), bounds("videos.inspector")))
        assertTrue(node(field).fetchSemanticsNode().config[SemanticsProperties.EditableText].text.startsWith("6"))
    }

    /** A form open in wide: the media list is disabled (not just untouchable), so TalkBack cannot activate it. The tools
     *  stay on until the form holds a change, which choosing another tool would drop; closing brings all back with the tab
     *  kept. Editing tools hold nothing, so only the timeline's clip actions wait for them. */
    @Test fun gatedToolsAreDisabledForTalkBack() {
        node("videos.tool.split").assertIsEnabled()
        openAudioGain()
        assertTrue(poll(10.0) { exists("videos.form") })
        node("videos.tool.split").assertIsEnabled()
        val field = "videos.form.clip.audioGain.db.value"
        node(field).performScrollTo().performClick(); idle()
        node(field).performTextReplacement("6"); idle()
        for (tag in listOf("videos.tool.split", "videos.tool.clip", "videos.undo")) node(tag).assertIsNotEnabled()
        node("videos.inspector.tab.media").performClick(); idle()
        node("videos.mediaColumn.photos").assertIsNotEnabled()
        node("videos.inspector.tab.properties").performClick(); idle()
        node("studio.panel.cancel").performClick(); idle()
        node("videos.tool.split").assertIsEnabled()
        assertTrue("the tab is kept", selected("videos.inspector.tab.properties"))
        assertTrue("Properties returns to the clip", poll(5.0) { exists("videos.inspector.clip") })
        // Editing tools: the toolbar's clip actions (wide has no context bar) wait.
        node("videos.timeline.duplicate").assertIsEnabled()
        node("videos.tool.tools").performClick(); idle()
        assertTrue("the tools are in the inspector", poll(10.0) { exists("studio.panel.close") })
        assertTrue(inside(bounds("studio.panel.close"), bounds("videos.inspector")))
        node("videos.tool.split").assertIsEnabled()
        node("videos.timeline.duplicate").assertIsNotEnabled()
        node("studio.panel.close").performClick(); idle()
        node("videos.tool.split").assertIsEnabled()
        node("videos.timeline.duplicate").assertIsEnabled()
    }

    /** Back with a form parked behind another tab closes that form, as Back does for a shown one: never the project. */
    @Test fun backWithParkedFormDoesNotCloseProject() {
        openAudioGain()
        val field = "videos.form.clip.audioGain.db.value"
        node(field).performScrollTo().performClick(); idle()
        node(field).performTextReplacement("6"); idle()
        node("videos.inspector.tab.history").performClick(); idle()
        androidx.test.espresso.Espresso.pressBackUnconditionally(); idle()
        assertTrue("the project stays open", main { model.open })
        assertEquals("Back closed the form", null, main { model.selectedCommand })
        assertTrue(selected("videos.inspector.tab.history"))
    }

    /** The same for Editing tools parked behind another tab: Back goes up a page, then closes them. */
    @Test fun backWithParkedToolsDoesNotCloseProject() {
        node("videos.tool.tools").performClick(); idle()
        node("videos.tools.page.scopes").performScrollTo().performClick(); idle()
        node("videos.inspector.tab.media").performClick(); idle()
        androidx.test.espresso.Espresso.pressBackUnconditionally(); idle()
        assertTrue(main { model.open })
        assertEquals("up a page", "", main { model.toolsPage })
        assertTrue(main { model.toolsOpen })
        androidx.test.espresso.Espresso.pressBackUnconditionally(); idle()
        assertTrue(main { model.open })
        assertFalse("then closed", main { model.toolsOpen })
    }

    /** Editing tools › Scopes in the inspector, then compact: the tools panel shows the same page; back to wide, inline. */
    @Test fun toolsPageSurvivesWideToCompact() {
        node("videos.tool.tools").performClick(); idle()
        node("videos.tools.page.scopes").performScrollTo().performClick(); idle()
        assertTrue("the page shows in place", poll(5.0) { exists("studio.panel.back") })
        wide(false)
        assertTrue("compact: the panel on the same page", poll(10.0) { !exists("videos.inspector") && exists("studio.panel.back") })
        wide(true)
        assertTrue(poll(10.0) { exists("videos.inspector") && exists("studio.panel.back") })
        node("studio.panel.back").performClick(); idle()
        assertTrue("back to the list", poll(5.0) { exists("videos.tools.page.scopes") && !exists("studio.panel.back") })
    }

    /** Editing tools › Keyframe graph with a keyframe chosen and its interpolation changed but not applied: another
     *  inspector tab, then compact, then wide again show the same keyframe and the unapplied Hold (the
     *  page's choices once lived in the host's `remember`). Back to the list and in again starts fresh. */
    @Test fun toolsDraftsSurviveTabAndWideToCompact() {
        run("effects.apply", JSONObject().put("clips", JSONArray().put(clip)).put("effect", "tint"))
        node("videos.tool.tools").performClick(); idle()
        node("videos.tools.page.keyframes").performScrollTo().performClick(); idle()
        compose.onNode(hasText(app.getString(R.string.videos_keyframes_toggle)), useUnmergedTree = true).performScrollTo().performClick(); idle()
        // The keyframe's row: "Source frame <n>", n its source frame.
        fun keyTimes() = model.selected?.optJSONArray("effects").objects().firstOrNull()?.optJSONObject("params")?.let { params ->
            params.keys().asSequence().sorted().firstOrNull()?.let { params.optJSONObject(it)?.optJSONArray("points").objects().map { point -> point.getLong("time") } } }.orEmpty()
        assertTrue("a keyframe at the playhead: ${model.error}", waitFor(10.0) { keyTimes().isNotEmpty() })
        val label = app.getString(R.string.videos_keyframes_source_frame_n, main { keyTimes().first() / model.ticksPerFrame })
        val key = compose.onNode(hasText(label), useUnmergedTree = true)
        assertTrue(label, poll(10.0) { compose.onAllNodes(hasText(label), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() })
        key.performScrollTo().performClick(); idle()
        val interpolation = "videos.tools.keyframes.interpolation"
        node(interpolation).performScrollTo().performClick(); idle()
        val hold = app.getString(R.string.videos_choice_hold)
        compose.onNode(hasText(hold), useUnmergedTree = true).performClick(); idle()
        fun shown() = compose.onNodeWithTag(interpolation, useUnmergedTree = true).fetchSemanticsNode().config.getOrElse(SemanticsProperties.StateDescription) { "" }
        assertEquals(hold, shown())
        node("videos.inspector.tab.media").performClick(); idle()
        node("videos.inspector.tab.properties").performClick(); idle()
        assertTrue("another tab keeps the keyframe", poll(5.0) { exists(interpolation) })
        assertEquals("and its unapplied interpolation", hold, shown())
        wide(false)
        assertTrue("compact: the panel on the same keyframe", poll(10.0) { !exists("videos.inspector") && exists(interpolation) })
        assertEquals(hold, shown())
        wide(true)
        assertTrue(poll(10.0) { exists("videos.inspector") && exists(interpolation) })
        assertEquals(hold, shown())
        node("studio.panel.back").performClick(); idle()
        node("videos.tools.page.keyframes").performScrollTo().performClick(); idle()
        assertTrue("in again: no keyframe chosen", poll(5.0) { exists("studio.panel.back") && !exists(interpolation) })
    }

    /** Effect controls' eyedropper armed in the inspector stays armed in compact, and a tab switch keeps it too. */
    @Test fun eyedropperSurvivesWideToCompact() {
        run("effects.apply", JSONObject().put("clips", JSONArray().put(clip)).put("effect", "tint"))
        node("videos.tool.clip").performClick(); idle()
        compose.onNode(hasText(app.getString(R.string.videos_form_effect_controls)), useUnmergedTree = true).performScrollTo().performClick(); idle()
        val row = "videos.form.effects.setParam.black"
        node("$row.eyedropper").performScrollTo().performClick(); idle()
        assertEquals(row, main { model.samplingId })
        wide(false)
        assertTrue("compact: the form in the bottom panel", poll(10.0) { !exists("videos.inspector") && exists("videos.form") })
        assertEquals("still armed", row, main { model.samplingId })
        wide(true)
        assertTrue(poll(10.0) { exists("videos.inspector") })
        assertEquals("still armed in wide", row, main { model.samplingId })
        node("studio.panel.cancel").performClick(); idle()
        assertEquals("a close ends it", null, main { model.samplingId })
    }

    /** Mask controls show their mask on the preview; another tab keeps the form and the mask, and closing ends them. */
    @Test fun tabSwitchEndsNothing() {
        run("masks.add", JSONObject().put("clip", clip).put("shape", "ellipse").put("center", JSONArray(listOf(640, 360))).put("size", JSONArray(listOf(400, 300))))
        node("videos.tool.clip").performClick(); idle()
        val title = app.getString(VideoCommandLabels.table.getValue("masks.set").title)
        compose.onNode(hasText(title), useUnmergedTree = true).performScrollTo().performClick(); idle()
        assertTrue("the mask on the preview", waitFor(10.0) { model.previewTool.target is VideoPreviewTarget.Mask })
        node("videos.inspector.tab.history").performClick(); idle()
        assertTrue(selected("videos.inspector.tab.history"))
        assertTrue("parked: out of TalkBack's tree", merged("videos.form") == 0)
        assertTrue("the mask stays", main { model.previewTool.target is VideoPreviewTarget.Mask })
        node("videos.inspector.tab.properties").performClick(); idle()
        assertEquals("the form shows again", 1, merged("videos.form"))
        assertTrue("in the inspector", inside(bounds("videos.form"), bounds("videos.inspector")))
        node("studio.panel.cancel").performClick(); idle()
        assertTrue("a close ends the mask", waitFor(5.0) { model.previewTool.target !is VideoPreviewTarget.Mask })
    }

    /** The Title panel's text typed in wide keeps its typing session through compact and back (one undo step). */
    @Test fun titleTypingSurvivesWideToCompact() {
        val title = main { VideoTitleModel.firstTitle(model.sequence.optJSONArray("video")!!.optJSONObject(1)!!.optJSONArray("items")!!.optJSONObject(0)) }
        assertNotNull(title)
        main { model.titles.openPanel(title!!) }
        assertTrue(poll(10.0) { exists("videos.panel.title.text") })
        node("videos.panel.title.text").performScrollTo().performClick(); idle()
        node("videos.panel.title.text").performTextReplacement("AB"); compose.waitForIdle()
        val session = main { model.titles.editing?.session }
        assertNotNull("typing", session)
        wide(false)
        assertTrue(poll(10.0) { !exists("videos.inspector") && exists("videos.panel.title.text") })
        Thread.sleep(300); compose.waitForIdle()
        assertEquals("the same typing session", session, main { model.titles.editing?.session })
        wide(true)
        assertTrue(poll(10.0) { exists("videos.inspector") && exists("videos.panel.title.text") })
        Thread.sleep(300); compose.waitForIdle()
        assertEquals("the same typing session, back in wide", session, main { model.titles.editing?.session })
        assertEquals("AB", node("videos.panel.title.text").fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
        // Another tab hides the panel and ends nothing: the session and its layer stay.
        node("videos.inspector.tab.history").performClick(); idle()
        Thread.sleep(300); compose.waitForIdle()
        assertTrue("parked: out of TalkBack's tree", compose.onAllNodes(hasTestTag("videos.panel.title.text")).fetchSemanticsNodes().isEmpty())
        assertEquals("a tab switch keeps the session", session, main { model.titles.editing?.session })
        node("videos.inspector.tab.properties").performClick(); idle()
        assertEquals("AB", node("videos.panel.title.text").fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
        // Closing the panel ends the session at once: one step with the typed text.
        node("studio.panel.close").performClick(); idle()
        assertEquals(null, main { model.titles.editing })
        assertTrue("the title reads AB", waitFor(10.0) { !model.busy && model.titles.text(title!!) == "AB" })
    }
}
