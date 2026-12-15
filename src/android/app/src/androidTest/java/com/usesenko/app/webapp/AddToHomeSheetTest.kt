package com.usesenko.app.webapp

import android.graphics.Bitmap
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoTheme
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID

class AddToHomeSheetTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private fun label(id: Int) = ui.activity.getString(id)
    private fun observe(name: String, fields: Map<String, Any>) {
        val actual = JSONObject(fields)
        android.util.Log.i("SenkoLauncherCheck", "$name|$actual")
        if (InstrumentationRegistry.getArguments().getString("launcherRecord") == "true") return
        val expected = instrumentation.context.assets.open("web-app-launcher.json").bufferedReader().use { JSONObject(it.readText()).getJSONObject(name) }
        if(name == "layout") {
            assertEquals(expected.keys().asSequence().toSet(), actual.keys().asSequence().toSet())
            // Compare gaps between measured elements. A wider window may unwrap the
            // heading/path/button, changing absolute positions and text heights.
            fun gap(data: JSONObject, before: String, after: String) = data.getDouble(after+"Top") - data.getDouble(before+"Top") - data.getDouble(before+"Height")
            for ((before, after) in listOf("heading" to "title", "title" to "field", "field" to "session", "session" to "path", "path" to "icons")) {
                assertEquals("layout.$before-to-$after", gap(expected,before,after), gap(actual,before,after),0.75)
            }
            fun galleryCenter(data: JSONObject) = gap(data,"icons","gallery") + data.getDouble("galleryHeight")/2
            assertEquals("layout.icon-row-to-gallery",galleryCenter(expected),galleryCenter(actual),0.75)
            assertEquals("layout.fieldHeight",expected.getDouble("fieldHeight"),actual.getDouble("fieldHeight"),0.75)
        } else assertEquals(name, expected.toString(), actual.toString())
    }
    private val ownedSessions = mutableListOf<File>()
    private val recomposers = mutableListOf<androidx.compose.runtime.Recomposer>()
    @org.junit.After fun closeCompositions() { instrumentation.runOnMainSync { recomposers.forEach { it.cancel() } }; ownedSessions.forEach { it.deleteRecursively() } }
    private fun nativeContent(content: @androidx.compose.runtime.Composable () -> Unit) {
        ui.activityRule.scenario.onActivity { activity ->
            val context = androidx.compose.ui.platform.AndroidUiDispatcher.CurrentThread
            val recomposer = androidx.compose.runtime.Recomposer(context).also(recomposers::add)
            activity.lifecycleScope.launch(context) { recomposer.runRecomposeAndApplyChanges() }
            activity.setContent(parent = recomposer, content = content)
        }
    }
    private fun facade(): Class<*> = sequenceOf("AddToHomeSheetKt", "SaveWebAppSheetKt")
        .mapNotNull { runCatching { Class.forName("com.usesenko.app.webapp.$it") }.getOrNull() }.first()
    private fun fixture(action: (File) -> Unit) {
        val directory = File(ui.activity.cacheDir, "launcher-fixture-${UUID.randomUUID()}").apply { mkdirs() }
        try { action(directory) } finally { directory.deleteRecursively() }
    }
    private fun labels(): String = ui.onAllNodes(isRoot(), true).fetchSemanticsNodes().flatMap { root ->
        fun flatten(node: androidx.compose.ui.semantics.SemanticsNode): List<androidx.compose.ui.semantics.SemanticsNode> = listOf(node) + node.children.flatMap(::flatten)
        flatten(root)
    }.flatMap { node -> node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty() + node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text } }.distinct().sorted().joinToString("|")
    private fun capture(name: String) {
        if (InstrumentationRegistry.getArguments().getString("launcherCapture") != "true") return
        val bitmap = requireNotNull(instrumentation.uiAutomation.takeScreenshot())
        emitBitmap(name, bitmap)
        bitmap.recycle()
    }
    private fun emitBitmap(name: String, bitmap: Bitmap) {
        if (InstrumentationRegistry.getArguments().getString("launcherCapture") != "true") return
        val bytes = java.io.ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
        val prefix = InstrumentationRegistry.getArguments().getString("launcherCapturePrefix").orEmpty()
        val chunks = android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP).chunked(2000)
        chunks.forEachIndexed { index, data -> android.util.Log.i("SenkoWebPreviewPNG", "$prefix$name|$index|$data"); Thread.sleep(3) }
        val hash = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        android.util.Log.i("SenkoWebPreviewPNG", "$prefix$name|END|${chunks.size}|$hash")
    }
    @Test fun htmlTitleContract() = fixture { directory ->
        val parse = facade().getDeclaredMethod("parseHtmlTitle", File::class.java).apply { isAccessible = true }
        val cases = linkedMapOf("normal" to "<title>Local app</title>", "case" to "<TITLE> CAPS </TITLE>",
            "entities" to "<title>A &amp; B &#35; &#x41;</title>", "multiline" to "<title>one\ntwo</title>",
            "empty" to "<title> </title>", "missing" to "<h1>No title</h1>",
            "attributes" to "<title data-x='x'>Attributed</title>", "multiple" to "<title>First</title><title>Second</title>")
        val values = linkedMapOf<String, Any>()
        cases.forEach { (name, html) ->
            val file = File(directory, "$name.html").apply { writeText(html) }
            values[name] = parse.invoke(null, file) ?: JSONObject.NULL
        }
        values["absentFile"] = parse.invoke(null, File(directory, "absent.html")) ?: JSONObject.NULL
        observe("titles", values)
    }
    @Test fun titleReadsStopAtTheHeaderBoundary() = fixture { directory ->
        val parse = facade().getDeclaredMethod("parseHtmlTitle", File::class.java).apply { isAccessible = true }
        val file=File(directory,"large.html")
        file.writeText("<title>Early</title>" + "x".repeat(1024*1024))
        assertEquals("Early",parse.invoke(null,file))
        val title="<title>Boundary</title>"
        file.writeText("x".repeat(64*1024-title.length)+title+"tail")
        assertEquals("Boundary",parse.invoke(null,file))
        file.writeText("x".repeat(64*1024)+"<title>Too late</title>")
        assertNull(parse.invoke(null,file))
        file.writeText("é".repeat(32*1024)+"<title>Too late in UTF-8</title>")
        assertNull(parse.invoke(null,file))
    }
    private fun invalidHost(directorySource: Boolean) = fixture { directory ->
        val file=File(directory,"missing.html")
        if(directorySource) file.mkdir()
        val shown=mutableStateOf(true)
        val source=WebAppSource.HostFile(file,file.name,"shared",null,"/var/senko/shared/missing.html")
        // The failure is a passing note inside the sheet now (it was a system toast).
        nativeContent { SenkoTheme(darkTheme=false) { if(shown.value) AddToHomeSheet(source) { shown.value=false } } }
        waitForNote(label(R.string.webapp_pin_failed))
        ui.onNode(hasText(label(R.string.webapp_sheet_cta)) and hasClickAction()).assertIsNotEnabled()
        ui.onNodeWithText(label(R.string.cancel)).performClick()
        ui.runOnIdle { assertFalse(shown.value) }
    }
    /** Style roles leave the line height to the font ("unspecified"); a NaN would not survive JSON. */
    private fun lineHeightOf(value: androidx.compose.ui.unit.TextUnit): Any = if (value == androidx.compose.ui.unit.TextUnit.Unspecified) "unspecified" else value.value.toDouble()
    /** Waits for the passing note, then checks TalkBack hears it (a polite live region), as the toast was announced. */
    private fun waitForNote(text: String) {
        ui.waitUntil(5_000) { ui.onAllNodes(hasText(text)).fetchSemanticsNodes().isNotEmpty() }
        ui.onNode(androidx.compose.ui.test.hasTestTag("senko-passing-note") and hasText(text))
            .assert(androidx.compose.ui.test.SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion,
                androidx.compose.ui.semantics.LiveRegionMode.Polite))
    }
    @Test fun missingHostCannotBeSaved() = invalidHost(false)
    @Test fun directoryHostCannotBeSaved() = invalidHost(true)
    @Test fun presetBitmapContract() {
        val preset = Class.forName("com.usesenko.app.webapp.IconPreset")
        val choice = Class.forName("com.usesenko.app.webapp.IconChoice")
        val constructor = Class.forName("com.usesenko.app.webapp.IconChoice\$Preset").getDeclaredConstructor(preset).apply { isAccessible = true }
        val render = facade().getDeclaredMethod("renderIconBitmap", android.content.Context::class.java, choice, String::class.java).apply { isAccessible = true }
        for (entry in requireNotNull(preset.enumConstants)) {
            val bitmap = render.invoke(null, ui.activity, constructor.newInstance(entry), "Fixture") as Bitmap
            observe("icon-" + (entry as Enum<*>).name, linkedMapOf("width" to bitmap.width, "height" to bitmap.height,
                "corner" to bitmap.getPixel(0,0), "edge" to bitmap.getPixel(bitmap.width / 2, 0), "center" to bitmap.getPixel(bitmap.width / 2,bitmap.height / 2)))
            emitBitmap("launcher-icon-" + (entry as Enum<*>).name.lowercase(), bitmap)
            bitmap.recycle()
        }
    }
    @Test fun imageBitmapContract() = fixture { directory ->
        val file = File(directory, "wide.png")
        val input = Bitmap.createBitmap(24,16,Bitmap.Config.ARGB_8888).apply { eraseColor(android.graphics.Color.RED) }
        file.outputStream().use { input.compress(Bitmap.CompressFormat.PNG,100,it) }; input.recycle()
        val choice = Class.forName("com.usesenko.app.webapp.IconChoice")
        val render = facade().getDeclaredMethod("renderIconBitmap", android.content.Context::class.java, choice, String::class.java).apply { isAccessible = true }
        for (kind in listOf("Webpage", "Gallery")) for (present in listOf(true,false)) {
            val selectedFile = if(present) file else File(directory,"missing.png")
            val type = if(kind == "Gallery") Uri::class.java else String::class.java
            val ctor = Class.forName("com.usesenko.app.webapp.IconChoice\$" + kind).getDeclaredConstructor(type).apply { isAccessible = true }
            val value = if(kind == "Gallery") Uri.fromFile(selectedFile) else selectedFile.path
            val result = render.invoke(null,ui.activity,ctor.newInstance(value),"Fixture") as Bitmap
            observe("image-$kind-$present", linkedMapOf("width" to result.width,"height" to result.height,
                "corner" to result.getPixel(0,0),"edge" to result.getPixel(96,0),"center" to result.getPixel(96,96)))
            result.recycle()
        }
    }
    private fun sheet(attachment: Boolean, withTitle: Boolean) = fixture { directory ->
        val file = File(directory, "fixture.page.html").apply { writeText(if (withTitle) "<html><title>Native launcher</title><body>Fixture</body></html>" else "<html><body>Fixture</body></html>") }
        val session = "launcher-sheet-${UUID.randomUUID()}"
        ownedSessions += File(ui.activity.filesDir, "sessions/$session")
        val source = if (attachment) WebAppSource.ChatAttachment(Uri.fromFile(file), file.name, session, "Fixture session")
            else WebAppSource.HostFile(file, file.name, "shared", null, "/var/senko/shared/fixture.page.html")
        val shown = mutableStateOf(true)
        nativeContent { SenkoTheme(darkTheme = false) { if(shown.value) AddToHomeSheet(source) { shown.value = false } } }
        ui.waitUntil(10_000) { ui.onAllNodes(hasSetTextAction()).fetchSemanticsNodes().firstOrNull()?.config?.getOrNull(SemanticsProperties.EditableText)?.text == "fixture.page" }
        Thread.sleep(500); ui.waitForIdle()
        val name = if (attachment) "attachment" else if(withTitle) "host" else "fallback"
        observe(name, linkedMapOf("labels" to labels(), "title" to ui.onNode(hasSetTextAction()).fetchSemanticsNode().config[SemanticsProperties.EditableText].text,
            "ctaEnabled" to !ui.onNode(hasText(label(R.string.webapp_sheet_cta)) and hasClickAction()).fetchSemanticsNode().config.contains(SemanticsProperties.Disabled)))
        if(name == "host") {
            val layout = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
            val heading = ui.onAllNodesWithText(label(R.string.webapp_add_to_home), useUnmergedTree = true).fetchSemanticsNodes().first()
            ui.runOnIdle { heading.config[androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult].action?.invoke(layout) }
            val style = layout.first().layoutInput.style
            observe("heading", linkedMapOf("fontSize" to style.fontSize.value.toDouble(), "fontWeight" to (style.fontWeight?.weight ?: 0), "lineHeight" to lineHeightOf(style.lineHeight)))
            val geometry = linkedMapOf<String,Any>()
            val fonts = linkedMapOf<String,Any>()
            val density = ui.activity.resources.displayMetrics.density
            val footer = ui.onNode(hasText(label(R.string.webapp_sheet_cta)) and hasClickAction()).fetchSemanticsNode().boundsInRoot.bottom
            val nodes = linkedMapOf("heading" to heading,
                "title" to ui.onNodeWithText(label(R.string.webapp_sheet_title_label)).fetchSemanticsNode(),
                "session" to ui.onNodeWithText(label(R.string.webapp_sheet_session_label)).fetchSemanticsNode(),
                "path" to ui.onNodeWithText("/var/senko/shared/fixture.page.html").fetchSemanticsNode(),
                "icons" to ui.onNodeWithText(label(R.string.webapp_sheet_icon_label)).fetchSemanticsNode(),
                "gallery" to ui.onNodeWithText(label(R.string.webapp_sheet_icon_pick)).fetchSemanticsNode(),
                "field" to ui.onNode(hasSetTextAction()).fetchSemanticsNode())
            nodes.forEach { (key,node) ->
                val b=node.boundsInRoot
                geometry[key+"Top"] = ((b.top-footer)/density).toDouble()
                geometry[key+"Height"] = (b.height/density).toDouble()
                val results=mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
                ui.runOnIdle { node.config.getOrNull(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult)?.action?.invoke(results) }
                results.firstOrNull()?.layoutInput?.style?.let { textStyle ->
                    fonts[key+"Size"] = textStyle.fontSize.value.toDouble()
                    fonts[key+"Line"] = lineHeightOf(textStyle.lineHeight)
                    fonts[key+"Weight"] = textStyle.fontWeight?.weight ?: 0
                }
            }
            observe("layout",geometry); observe("typography",fonts)
        }
        capture("launcher-$name")
        ui.onNode(hasSetTextAction()).performTextReplacement("   ")
        observe("$name-blank", mapOf("ctaEnabled" to !ui.onNode(hasText(label(R.string.webapp_sheet_cta)) and hasClickAction()).fetchSemanticsNode().config.contains(SemanticsProperties.Disabled)))
        ui.onNodeWithText(label(R.string.cancel)).performClick()
        ui.runOnIdle { assertFalse(shown.value) }
    }
    @Test fun hostFileSheet() = sheet(false, true)
    @Test fun attachmentSheet() = sheet(true, true)
    @Test fun fallbackTitleSheet() = sheet(false, false)
    private fun persistedShortcut(attachment: Boolean, gallery: Boolean, webpage: Boolean = false, book: Boolean = false, hostScope: String = "shared", removeBeforeSave: Boolean = false) = fixture { directory ->
        val file = File(directory, "fixture.html").apply { writeText("<html><title>Save fixture</title>" + (if(webpage) "<link rel='icon' href='gallery.png'>" else "") + "<body>Fixture</body></html>") }
        val session = "launcher-fixture-${UUID.randomUUID()}"
        ownedSessions += File(ui.activity.filesDir, "sessions/$session")
        val source = if (attachment) WebAppSource.ChatAttachment(Uri.fromFile(file), file.name, session, "Fixture session")
            else WebAppSource.HostFile(file, file.name, hostScope, if(hostScope == "shared") null else "host-context", "/var/senko/shared/fixture.html")
        val repo = (ui.activity.application as com.usesenko.app.SenkoApp).webAppShortcutRepository
        val existing = kotlinx.coroutines.runBlocking { repo.list().map { it.id }.toSet() }
        val title = "Launcher fixture ${UUID.randomUUID()}"
        val shown = mutableStateOf(true)
        val galleryFile = File(directory, "gallery.png")
        val bitmap = Bitmap.createBitmap(if(webpage) 256 else 24, if(webpage) 256 else 16, Bitmap.Config.ARGB_8888).apply { eraseColor(android.graphics.Color.RED) }
        galleryFile.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }; bitmap.recycle()
        if(webpage) {
            val forms = listOf("<link rel=\"icon\" type=\"image/png\" sizes=\"256x256\" href=\"gallery.png\" />",
                "<link rel=\"icon\" href=\"${galleryFile.path}\" />", "<link rel=\"apple-touch-icon\" href=\"gallery.png\" />")
            for ((index, form) in forms.withIndex()) {
                file.writeText("<html><head>$form</head><body>Fixture</body></html>")
                val candidate = WebAppIconExtractor.extractFromHtml(file.path)?.localPath
                observe("extraction-$index", mapOf("candidate" to (candidate?.replace(directory.path,"<fixture>") ?: "nil")))
                if(candidate != null) break
            }
        }
        var pickerIntent: android.content.Intent? = null
        val pickerOwner = object : androidx.activity.result.ActivityResultRegistryOwner {
            override val activityResultRegistry = object : androidx.activity.result.ActivityResultRegistry() {
                override fun <I, O> onLaunch(requestCode: Int, contract: androidx.activity.result.contract.ActivityResultContract<I, O>, input: I, options: androidx.core.app.ActivityOptionsCompat?) {
                    pickerIntent = contract.createIntent(ui.activity, input)
                    dispatchResult(requestCode, android.app.Activity.RESULT_OK, android.content.Intent().setData(Uri.fromFile(galleryFile)))
                }
            }
        }
        try {
            nativeContent { androidx.compose.runtime.CompositionLocalProvider(androidx.activity.compose.LocalActivityResultRegistryOwner provides pickerOwner) { SenkoTheme(darkTheme = false) { if (shown.value) AddToHomeSheet(source) { shown.value = false } } } }
            ui.waitUntil(10_000) { ui.onAllNodes(hasSetTextAction()).fetchSemanticsNodes().firstOrNull()?.config?.getOrNull(SemanticsProperties.EditableText)?.text == "fixture" }
            Thread.sleep(500); ui.waitForIdle()
            ui.onNode(hasSetTextAction()).performTextReplacement("  $title  ")
            if (webpage) {
                Thread.sleep(500); ui.waitForIdle()
                observe("webpage-sheet", mapOf("labels" to labels()))
                capture("launcher-webpage")
            }
            if (book) ui.onNode(hasScrollToIndexAction()).onChildren().filter(hasClickAction())[2].performClick()
            if(gallery) {
                val caption = ui.onNodeWithText(label(R.string.webapp_sheet_icon_pick)).fetchSemanticsNode().boundsInRoot
                val option = ui.onAllNodes(hasClickAction()).fetchSemanticsNodes().first { node ->
                    val b = node.boundsInRoot
                    kotlin.math.abs(b.center.y - caption.center.y) < 5 && b.right <= caption.left
                }
                ui.onNode(SemanticsMatcher("gallery option") { it.id == option.id }).performClick()
                ui.waitUntil(5_000) { pickerIntent != null }
                ui.waitForIdle()
                observe("picker", linkedMapOf("action" to (pickerIntent?.action ?: "nil"), "type" to (pickerIntent?.type ?: "nil")))
            }
            if(removeBeforeSave) {
                assertTrue(file.delete())
                ui.onNode(hasText(label(R.string.webapp_sheet_cta)) and hasClickAction()).performClick()
                waitForNote(label(R.string.webapp_pin_failed))
                assertFalse(kotlinx.coroutines.runBlocking { repo.list().any { it.id !in existing && it.title == title } })
                return@fixture
            }
            ui.onNode(hasText(label(R.string.webapp_sheet_cta)) and hasClickAction()).performClick()
            ui.waitUntil(10_000) { kotlinx.coroutines.runBlocking { repo.list().any { it.id !in existing && it.title == title } } }
            val record = kotlinx.coroutines.runBlocking { repo.list().first { it.id !in existing && it.title == title } }
            val iconFile = record.iconCachePath?.let(::File)
            val savedIcon = iconFile?.let { android.graphics.BitmapFactory.decodeFile(it.path) }
            observe("saved-" + (if (attachment) "attachment" else "host") + (if (gallery) "-gallery" else if(webpage) "-webpage" else if(book) "-book" else if(hostScope != "shared") "-$hostScope" else ""), linkedMapOf(
                "path" to record.htmlPath.replace(Regex("[0-9a-f]{8}-[0-9a-f-]{27,}"), "<copy-id>"), "scope" to record.pathScope, "context" to (record.scopeContext?.replace(session, "<session>") ?: JSONObject.NULL),
                "icon" to record.iconRef.replace(directory.path, "<fixture>"), "sourceSession" to (record.sourceSessionId?.replace(session, "<session>") ?: JSONObject.NULL),
                "copyExists" to (if(attachment) WebAppPathResolver.resolve(ui.activity, record)?.exists() == true else true),
                "copyLocation" to (if(attachment) WebAppPathResolver.resolve(ui.activity, record)?.path?.removePrefix(ui.activity.filesDir.path)?.replace(session,"<session>")?.replace(Regex("[0-9a-f]{8}-[0-9a-f-]{27,}"), "<copy-id>") ?: "nil" else "host"),
                "iconCache" to (iconFile?.exists() == true), "iconWidth" to (savedIcon?.width ?: 0),
                "iconHeight" to (savedIcon?.height ?: 0), "iconCenter" to (savedIcon?.getPixel(savedIcon.width/2,savedIcon.height/2) ?: 0)))
            savedIcon?.recycle()
            // A pin request may open launcher-owned confirmation. Never confirm it.
            Thread.sleep(300)
            instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
        } finally {
            ui.runOnIdle { shown.value = false }
            val created = kotlinx.coroutines.runBlocking { repo.list().filter { it.id !in existing && it.title == title } }
            created.forEach { record ->
                if (attachment) WebAppPathResolver.resolve(ui.activity, record)?.parentFile?.deleteRecursively()
                record.iconCachePath?.let { File(it).delete() }
                kotlinx.coroutines.runBlocking { repo.delete(record.id) }
            }
        }
    }
    @Test fun hostShortcutMetadata() = persistedShortcut(false, false)
    @Test fun attachmentShortcutMetadata() = persistedShortcut(true, false)
    @Test fun galleryShortcutMetadata() = persistedShortcut(false, true)
    @Test fun webpageShortcutMetadata() = persistedShortcut(false, false, webpage = true)
    @Test fun bookShortcutMetadata() = persistedShortcut(false, false, book = true)
    @Test fun sessionHostShortcutMetadata() = persistedShortcut(false, false, hostScope = "session_attachment")
    @Test fun sourceRemovedBeforeSaveCreatesNoShortcut() = persistedShortcut(false, false, removeBeforeSave = true)
    @Test fun mountHostShortcutMetadata() = persistedShortcut(false, false, hostScope = "mount")

}
