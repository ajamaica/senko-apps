package com.usesenko.app

import android.content.ContextWrapper
import com.usesenko.app.agent.shell.OnDemandBash
import com.usesenko.app.browser.BrowserHistoryStore
import com.usesenko.app.data.db.ChatDao
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.debug.ChatMutationMethods
import com.usesenko.app.debug.RPCException
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.PermissionCategory
import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.offload.ShizukuBackend
import com.usesenko.app.offload.ShizukuManager
import com.usesenko.app.offload.WeatherManager
import com.usesenko.app.offload.WeatherText
import com.usesenko.app.scheduled.ScheduledRepeatMode
import com.usesenko.app.scheduled.ScheduledTask
import com.usesenko.app.service.AgentForegroundService
import com.usesenko.app.share.ChatExporter
import com.usesenko.app.tools.FileEditTool
import com.usesenko.app.tools.FileReadTool
import com.usesenko.app.tools.FileWriteTool
import com.usesenko.app.tools.ReadImageTool
import com.usesenko.app.webapp.WebAppActivity
import java.io.File
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Modifier
import java.lang.reflect.Proxy
import java.nio.file.Files
import java.util.Calendar
import java.util.TimeZone
import kotlin.coroutines.Continuation
import kotlin.coroutines.EmptyCoroutineContext
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Contract for the holes of `docs/cleanroom/android/tail-rest.md` that a JVM test reaches.
 * Everything runs in memory or in a temporary folder; no request leaves the process.
 */
class TailRestTest {

    private fun context() = object : ContextWrapper(null) {}

    // --- Hole 85: the shell executor's one method ------------------------------------------------

    @Test fun theBashProbeRunsThroughTheExecutorWithItsCommandAndTimeout() = runBlocking {
        OnDemandBash.markDisappeared()
        val calls = mutableListOf<Pair<String, Long>>()
        val outcome = OnDemandBash.ensureBash(context(), OnDemandBash.Executor { command, timeout ->
            calls += command to timeout
            0
        })
        assertSame(OnDemandBash.Outcome.Available, outcome)
        assertEquals(listOf("command -v bash >/dev/null 2>&1" to 15_000L), calls)
        OnDemandBash.markDisappeared()
    }

    // --- Holes 86 and 87: a new visit's id and time ----------------------------------------------

    @Test fun aRecordedVisitGetsAFreshIdAndTheTimeOfTheCall() {
        val folder = Files.createTempDirectory("tail-history").toFile()
        try {
            val file = File(folder, "history.json")
            val store = BrowserHistoryStore(file)
            val before = System.currentTimeMillis()
            store.record("https://one.example.invalid/a", "One")
            store.record("https://two.example.invalid/b", "Two")
            val after = System.currentTimeMillis()
            val entries = store.getEntries()
            assertEquals(2, entries.size)
            assertTrue(entries.all { it.id.isNotBlank() })
            assertNotEquals(entries[0].id, entries[1].id)
            assertTrue(entries.all { it.timestamp in before..after })
            assertEquals(setOf("one.example.invalid", "two.example.invalid"), entries.map { it.domain }.toSet())
            val stored = JSONArray(file.readText())
            assertEquals(entries.map { it.id }.toSet(), (0 until stored.length()).map { stored.getJSONObject(it).getString("id") }.toSet())
        } finally {
            folder.deleteRecursively()
        }
    }

    // --- Hole 90: the debug thinking level -------------------------------------------------------

    private fun readLevel(params: JSONObject): ThinkingLevel? {
        val method = ChatMutationMethods::class.java.declaredMethods.single {
            it.parameterTypes.toList() == listOf(JSONObject::class.java) && it.returnType == ThinkingLevel::class.java
        }
        method.isAccessible = true
        return try {
            method.invoke(ChatMutationMethods, params) as ThinkingLevel?
        } catch (wrapped: InvocationTargetException) {
            throw wrapped.targetException
        }
    }

    @Test fun theDebugThinkingLevelAcceptsTheSevenLevelNames() {
        val expected = mapOf(
            "off" to ThinkingLevel.OFF, "low" to ThinkingLevel.LOW, "medium" to ThinkingLevel.MEDIUM,
            "high" to ThinkingLevel.HIGH, "xhigh" to ThinkingLevel.XHIGH, "max" to ThinkingLevel.MAX,
            "ultra" to ThinkingLevel.ULTRA,
        )
        for ((word, level) in expected) {
            assertEquals(word, level, readLevel(JSONObject().put("thinkingLevel", word)))
            assertEquals(word, level, readLevel(JSONObject().put("thinkingLevel", " ${word.uppercase()} ")))
        }
        assertNull(readLevel(JSONObject()))
        assertNull(readLevel(JSONObject().put("thinkingLevel", "")))
    }

    @Test fun anUnknownDebugThinkingLevelIsAnInvalidParamsError() {
        val failure = runCatching { readLevel(JSONObject().put("thinkingLevel", "Turbo")) }.exceptionOrNull()
        assertTrue(failure is RPCException)
        failure as RPCException
        assertEquals(-32602, failure.code)
        assertEquals("Invalid thinkingLevel: turbo (expected off/low/medium/high/xhigh/max/ultra)", failure.message)
    }

    // --- Hole 94: the privileged service's state -------------------------------------------------

    @Test fun thePrivilegedStateFollowsBinderPermissionAndManager() {
        val method = ShizukuBackend.Companion::class.java.declaredMethods.single {
            it.parameterTypes.toList() == List(3) { java.lang.Boolean.TYPE } && it.returnType == ShizukuManager.State::class.java
        }
        method.isAccessible = true
        fun state(alive: Boolean, granted: Boolean, installed: Boolean) =
            method.invoke(ShizukuBackend.Companion, alive, granted, installed) as ShizukuManager.State
        for (installed in listOf(false, true)) {
            assertEquals(ShizukuManager.State.READY, state(true, true, installed))
            assertEquals(ShizukuManager.State.NEED_PERMISSION, state(true, false, installed))
        }
        for (granted in listOf(false, true)) {
            assertEquals(ShizukuManager.State.NOT_RUNNING, state(false, granted, true))
            assertEquals(ShizukuManager.State.NOT_INSTALLED, state(false, granted, false))
        }
    }

    // --- Hole 96: the first five tools of the permission registry --------------------------------

    @Test fun theRegistryOpensWithTheFivePrivacyToolsThatAskFirst() {
        val first = OffloadPermissionManager.toolRegistry.take(5)
        assertEquals(
            listOf(
                listOf("calendar", "Calendar"), listOf("location", "Location"), listOf("clipboard", "Clipboard"),
                listOf("contacts", "Contacts"), listOf("photos", "Photos"),
            ),
            first.map { listOf(it.toolName, it.displayName) },
        )
        assertTrue(first.all { it.category == PermissionCategory.PRIVACY })
        assertTrue(first.all { it.defaultLevel == PermissionLevel.ASK_ONCE })
        assertTrue(first.all { it.showInSettings })
        assertEquals(1, OffloadPermissionManager.toolRegistry.count { it.toolName == "calendar" })
        val names = OffloadPermissionManager.toolRegistry.map { it.toolName }
        val publicNames = listOf(
            "calendar", "location", "clipboard", "contacts", "photos", "images", "documents", "slides", "sheets",
            "videos", "browser_script", "sensors", "nfc", "speak", "media_player", "speech_recognition", "alarm",
            "weather", "notification", "device_info", "shizuku_cli",
        )
        // Code ships in every build; the other tools keep the same privacy prefix around it.
        val includesCode = com.usesenko.app.code.core.CodeFeature.isEnabled
        assertEquals(includesCode, "code" in names)
        assertEquals(includesCode, "machines" in names)
        assertEquals(publicNames, names.filterNot { it == "code" || it == "machines" })
        assertEquals(if (includesCode) 23 else 21, names.size)
        if (includesCode) {
            val code = OffloadPermissionManager.toolRegistry[6]
            assertEquals("code", code.toolName)
            assertEquals("Code", code.displayName)
            assertEquals(PermissionCategory.PRIVACY, code.category)
            assertEquals(PermissionLevel.ASK_ONCE, code.defaultLevel)
            assertTrue(code.showInSettings)
            // Build machines follows it: on by default, since senko-machines asks on its own card every time.
            val machines = OffloadPermissionManager.toolRegistry[7]
            assertEquals("machines", machines.toolName)
            assertEquals("Build machines", machines.displayName)
            assertEquals(PermissionCategory.PRIVACY, machines.category)
            assertEquals(PermissionLevel.BYPASS, machines.defaultLevel)
            assertTrue(machines.showInSettings)
        }
    }

    // --- Hole 97: the weather client --------------------------------------------------------------

    @Test fun theWeatherClientUsesShortTimeoutsAndNothingElse() {
        val field = WeatherManager::class.java.declaredFields.single { it.type == OkHttpClient::class.java }
        field.isAccessible = true
        val client = (if (Modifier.isStatic(field.modifiers)) field.get(null) else field.get(WeatherManager)) as OkHttpClient
        assertEquals(5_000, client.connectTimeoutMillis)
        assertEquals(8_000, client.readTimeoutMillis)
        assertEquals(12_000, client.callTimeoutMillis)
        val defaults = OkHttpClient()
        assertEquals(defaults.writeTimeoutMillis, client.writeTimeoutMillis)
        assertTrue(client.interceptors.isEmpty())
        assertTrue(client.networkInterceptors.isEmpty())
        assertEquals(defaults.followRedirects, client.followRedirects)
        assertEquals(defaults.retryOnConnectionFailure, client.retryOnConnectionFailure)
    }

    // --- Hole 98: the next trigger time ----------------------------------------------------------

    private fun <T> inZone(id: String, action: () -> T): T {
        val previous = TimeZone.getDefault()
        TimeZone.setDefault(TimeZone.getTimeZone(id))
        try { return action() } finally { TimeZone.setDefault(previous) }
    }

    private fun at(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int = 0, ms: Int = 0): Long =
        Calendar.getInstance().apply {
            clear(); set(year, month - 1, day, hour, minute, second); set(Calendar.MILLISECOND, ms)
        }.timeInMillis

    private fun task(mode: ScheduledRepeatMode, hour: Int, minute: Int, start: Long? = null, days: Set<Int> = emptySet()) =
        ScheduledTask(label = "Made-up", timeOfDayHour = hour, timeOfDayMinute = minute, repeatMode = mode,
            customDays = days, prompt = "made-up", startDateMs = start)

    @Test fun theNextTriggerIsTheTaskTimeOnTheDayWithSecondsCleared() = inZone("America/Mexico_City") {
        // Wednesday 2026-11-25 08:15:42.123.
        val now = at(2026, 11, 25, 8, 15, 42, 123)
        assertEquals(at(2026, 11, 25, 9, 30), task(ScheduledRepeatMode.DAILY, 9, 30).nextTriggerMs(now))
        assertEquals(at(2026, 11, 26, 7, 0), task(ScheduledRepeatMode.DAILY, 7, 0).nextTriggerMs(now))
        assertEquals(at(2026, 11, 26, 8, 15), task(ScheduledRepeatMode.ONCE, 8, 15).nextTriggerMs(now))
        // A start date later in the day than the task time: the first trigger is the next day.
        assertEquals(at(2026, 12, 2, 9, 30), task(ScheduledRepeatMode.DAILY, 9, 30, start = at(2026, 12, 1, 18, 0)).nextTriggerMs(now))
        assertEquals(at(2026, 12, 1, 9, 30), task(ScheduledRepeatMode.DAILY, 9, 30, start = at(2026, 12, 1, 0, 0)).nextTriggerMs(now))
        assertNull(task(ScheduledRepeatMode.DAILY, 9, 30).copy(enabled = false).nextTriggerMs(now))
        // Friday 18:00 after the time: the next weekday is Monday.
        val friday = at(2026, 11, 27, 18, 0)
        assertEquals(at(2026, 11, 30, 9, 0), task(ScheduledRepeatMode.WEEKDAYS, 9, 0).nextTriggerMs(friday))
        assertEquals(at(2026, 11, 29, 10, 5), task(ScheduledRepeatMode.CUSTOM, 10, 5, days = setOf(Calendar.SUNDAY)).nextTriggerMs(friday))
    }

    @Test fun aTaskTimeInTheSpringForwardGapMovesToTheHourAfter() {
        // 2026-03-08 02:30 does not exist in New York; the lenient calendar gives 03:30 that day.
        inZone("America/New_York") {
            val midnight = at(2026, 3, 8, 0, 0)
            assertEquals(at(2026, 3, 8, 3, 30), task(ScheduledRepeatMode.DAILY, 2, 30).nextTriggerMs(midnight))
        }
        inZone("America/Mexico_City") {
            val midnight = at(2026, 3, 8, 0, 0)
            assertEquals(at(2026, 3, 8, 2, 30), task(ScheduledRepeatMode.DAILY, 2, 30).nextTriggerMs(midnight))
        }
    }

    // --- Hole 99: the notification icon of the running tool -------------------------------------

    @Test fun theRunningToolPicksItsNotificationIcon() {
        val method = AgentForegroundService::class.java.declaredMethods.single {
            it.parameterTypes.toList() == listOf(String::class.java) && it.returnType == Integer.TYPE
        }
        method.isAccessible = true
        val unsafeField = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe").apply { isAccessible = true }
        val unsafe = unsafeField.get(null)
        val service = unsafe.javaClass.getMethod("allocateInstance", Class::class.java).invoke(unsafe, AgentForegroundService::class.java)
        fun icon(name: String?) = method.invoke(service, name) as Int
        val expected = mapOf(
            "shell_execute" to android.R.drawable.ic_menu_edit, "file_write" to android.R.drawable.ic_menu_edit,
            "file_edit" to android.R.drawable.ic_menu_edit, "file_read" to android.R.drawable.ic_menu_view,
            "read_image" to android.R.drawable.ic_menu_view, "browser_use" to android.R.drawable.ic_menu_compass,
            "memory_write" to android.R.drawable.ic_menu_save, "memory_get" to android.R.drawable.ic_menu_save,
            "web_search" to android.R.drawable.ic_menu_search,
        )
        for ((name, drawable) in expected) assertEquals(name, drawable, icon(name))
        for (other in listOf(null, "", "memory_delete", "Shell_Execute", "model_use")) {
            assertEquals("$other", android.R.drawable.ic_menu_manage, icon(other))
        }
    }

    // --- Holes 101-104: the parameters of the four file tools ------------------------------------

    private fun assertSchema(
        definition: com.usesenko.app.data.model.AgentToolDefinition,
        types: List<Pair<String, String>>, required: List<String>, ordering: List<String>,
    ) {
        assertEquals(types, definition.parameters.entries.map { it.key to it.value.type })
        assertTrue(definition.parameters.values.all { it.description.isNotBlank() && it.enumValues == null })
        assertEquals(required, definition.required)
        assertEquals(ordering, definition.propertyOrdering)
    }

    @Test fun theFileEditToolTakesTheseParameters() = assertSchema(
        FileEditTool.definition(),
        listOf("tool_title" to "string", "path" to "string", "old_string" to "string", "new_string" to "string", "replace_all" to "boolean"),
        listOf("tool_title", "path", "old_string", "new_string"),
        listOf("tool_title", "path", "old_string", "new_string", "replace_all"),
    )

    @Test fun theFileReadToolTakesTheseParameters() = assertSchema(
        FileReadTool.definition(),
        listOf("tool_title" to "string", "path" to "string", "offset" to "integer", "lines" to "integer", "max_length" to "integer", "direction" to "string"),
        listOf("tool_title", "path"),
        listOf("tool_title", "path", "offset", "lines", "direction", "max_length"),
    )

    @Test fun theFileWriteToolTakesTheseParameters() = assertSchema(
        FileWriteTool.definition(),
        listOf("tool_title" to "string", "path" to "string", "content" to "string", "append" to "boolean", "create_dirs" to "boolean"),
        listOf("tool_title", "path", "content"),
        listOf("tool_title", "path", "content", "append", "create_dirs"),
    )

    @Test fun theWriteToolSaysParentFoldersAreAlwaysMade() {
        // Fixed after the rewrite: the tool always makes missing parent folders, and the flag's text says so.
        val createDirs = FileWriteTool.definition().parameters.getValue("create_dirs").description
        assertTrue(createDirs, createDirs.contains("always created"))
        assertFalse(createDirs, createDirs.contains("When true"))
    }

    @Test fun theReadImageToolTakesTheseParameters() = assertSchema(
        ReadImageTool.definition(),
        listOf("tool_title" to "string", "path" to "string", "prompt" to "string"),
        listOf("tool_title", "path"),
        listOf("tool_title", "path", "prompt"),
    )

    // --- Holes 101-104: facts the descriptions must carry ----------------------------------------

    private fun describe(definition: com.usesenko.app.data.model.AgentToolDefinition, key: String): String =
        definition.parameters.getValue(key).description

    @Test fun theFileToolDescriptionsCarryTheirFactsAndExamples() {
        val edit = FileEditTool.definition()
        val read = FileReadTool.definition()
        val write = FileWriteTool.definition()
        val image = ReadImageTool.definition()
        assertTrue(describe(read, "max_length").contains("15000"))
        assertTrue(describe(read, "offset").contains("next_offset"))
        val replacement = describe(edit, "new_string").lowercase()
        assertTrue(replacement.contains("empty string") && replacement.contains("delete"))
        assertTrue(describe(image, "path").contains("senko://"))
        val titles = mapOf(
            edit to listOf("Fix typo in Python script", "Update config value"),
            read to listOf("Read Python script contents", "Check system configuration file"),
            write to listOf("Create Python statistics script", "Write configuration file"),
            image to listOf("View generated bar chart", "Inspect downloaded screenshot"),
        )
        for ((definition, examples) in titles) {
            val title = describe(definition, "tool_title")
            for (example in examples) assertTrue("${definition.name}: $example", title.contains(example))
        }
    }

    // --- Hole 105: a conversation's message export ------------------------------------------------

    private fun message(id: String, role: String, parts: String, at: Long, order: Int) =
        MessageEntity(id = id, sessionId = "s1", role = role, partsJson = parts, createdAt = at, sortOrder = order)

    private fun exportMessages(rows: List<MessageEntity>, format: String, folder: File): ChatExporter.Summary {
        val calls = mutableListOf<String>()
        val dao = Proxy.newProxyInstance(ChatDao::class.java.classLoader, arrayOf(ChatDao::class.java)) { _, method, raw ->
            val a = raw ?: emptyArray()
            when (method.name) {
                "messageCountForSession" -> { calls += "count"; rows.size }
                "loadMessagesPage" -> { calls += "page(${a[1]},${a[2]})"; rows.drop(a[1] as Int).take(a[2] as Int) }
                "toString" -> "FakeChatDao"
                "hashCode" -> 0
                "equals" -> false
                else -> error("unexpected ChatDao.${method.name}")
            }
        } as ChatDao
        val session = ChatSessionEntity(id = "s1", title = "Made-up chat", modelId = "m", createdAt = 1L, updatedAt = 2L)
        val method = ChatExporter::class.java.declaredMethods.single {
            it.parameterTypes.toList() == listOf(File::class.java, ChatSessionEntity::class.java, ChatRepository::class.java,
                String::class.java, Continuation::class.java)
        }
        method.isAccessible = true
        val continuation = object : Continuation<Any?> {
            override val context = EmptyCoroutineContext
            override fun resumeWith(result: Result<Any?>) = Unit
        }
        val summary = method.invoke(ChatExporter, folder, session, ChatRepository(dao), format, continuation) as ChatExporter.Summary
        assertEquals("count", calls.first())
        return summary
    }

    @Test fun anEmptyConversationExportsNothingAndCountsZero() {
        val folder = Files.createTempDirectory("tail-export").toFile()
        try {
            val summary = exportMessages(emptyList(), "text", folder)
            assertEquals(ChatExporter.Summary("text", 0, null, null, 0, 0, 0L), summary)
            assertEquals("Made-up chat\n\n", File(folder, "messages.txt").readText())
        } finally { folder.deleteRecursively() }
    }

    @Test fun theExportSummaryCountsMessagesMediaAndCharacters() {
        val folder = Files.createTempDirectory("tail-export").toFile()
        try {
            val rows = listOf(
                message("a", "user", """[{"type":"text","value":"Hello"},{"type":"image","path":"x.png"}]""", 100L, 0),
                message("b", "assistant", """[{"type":"text","value":"Hi"},{"type":"video","path":"v.mp4"},{"type":"image","path":"y.png"}]""", 200L, 1),
                message("c", "assistant", "not json", 300L, 2),
            )
            val text = exportMessages(rows, "text", folder)
            val written = File(folder, "messages.txt").readText()
            assertEquals("Made-up chat\n\nYou: Hello\n\nAssistant: Hi\n\nAssistant: not json\n\n", written)
            assertEquals(ChatExporter.Summary("text", 3, 100L, 300L, 2, 1, (written.length - "Made-up chat\n\n".length).toLong()), text)
            val json = exportMessages(rows, "json", folder)
            assertEquals(3, json.messageCount)
            assertEquals(100L, json.firstCreatedAt)
            assertEquals(300L, json.lastCreatedAt)
            assertEquals(2, json.imageAttachments)
            assertEquals(1, json.videoAttachments)
            val array = File(folder, "messages.json").readText()
            assertEquals(3, JSONArray(array).length())
            assertEquals((array.length - 2).toLong(), json.estimatedBytes + 2L)
        } finally { folder.deleteRecursively() }
    }

    // --- Second pass: the weather text's conditions (one table for both weather outputs) ------------

    @Test fun theWeatherTextNamesEachConditionByItsCode() {
        val expected = mapOf(
            0 to "Clear sky", 3 to "Overcast", 45 to "Foggy", 55 to "Dense drizzle", 67 to "Heavy freezing rain",
            77 to "Snow grains", 82 to "Violent rain showers", 99 to "Thunderstorm with heavy hail", 42 to "Unknown (code 42)",
        )
        for ((code, text) in expected) {
            val forecast = JSONObject().put("current", JSONObject().put("weather_code", code))
                .put("daily", JSONObject().put("time", JSONArray().put("2026-11-27")).put("weather_code", JSONArray().put(code)))
            val rendered = WeatherText.render(forecast, 1.0, 2.0)
            assertTrue("$code current", rendered.contains("\n  Conditions:  $text"))
            assertTrue("$code daily", rendered.contains(" | $text | rain "))
        }
    }

    // --- Hole 106: the web app's intent keys (the target-session extra is gone; WebAppLaunchTest) ---

    @Test fun theShortcutLaunchKeysStayWhatPinnedIconsCarry() {
        assertEquals("webapp_shortcut_id", WebAppActivity.EXTRA_SHORTCUT_ID)
        assertEquals("com.usesenko.app.action.OPEN_WEBAPP", WebAppActivity.ACTION_OPEN_WEBAPP)
    }
}
