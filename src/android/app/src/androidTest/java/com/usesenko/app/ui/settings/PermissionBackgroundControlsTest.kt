package com.usesenko.app.ui.settings

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import com.usesenko.app.speech.correction.VoiceCorrectionDb
import com.usesenko.app.ui.settings.permissions.AndroidPermissionSettingsOwner
import com.usesenko.app.ui.settings.permissions.PermissionSettingsOwner
import com.usesenko.app.ui.settings.permissions.LocalPermissionSettingsOwner
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import android.content.SharedPreferences
import android.content.res.Configuration
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.widthIn
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.settings.background.*
import kotlinx.coroutines.flow.MutableStateFlow
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.config.SenkoConfigPermissionStore
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.speech.correction.VoiceCorrectionConsent
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Before
import org.junit.After
import org.junit.Test
import org.junit.runner.RunWith
import java.util.Locale

@RunWith(AndroidJUnit4::class)
class PermissionBackgroundControlsTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private lateinit var savedPreferences: Map<SharedPreferences, Map<String, *>>
    private var savedConfigEnabled = true

    @Before fun preservePreferencesAndSingleton() {
        val context = compose.activity
        savedPreferences = listOf(
            "offload_permissions", "senko_config_permission", "voice_correction_prefs",
            "offload_permissions_asked",
        ).associate { name ->
            val prefs = context.getSharedPreferences(name, Context.MODE_PRIVATE)
            prefs to prefs.all.toMap()
        }
        savedConfigEnabled = SenkoConfigPermissionStore.enabled.value
    }

    @After fun restorePreferencesAndSingleton() {
        // Restore the live singleton first, then the exact raw map, including absent keys.
        SenkoConfigPermissionStore.setEnabled(savedConfigEnabled)
        savedPreferences.forEach { (prefs, values) ->
            val editor = prefs.edit().clear()
            values.forEach { (key, value) ->
                when (value) {
                    is Boolean -> editor.putBoolean(key, value)
                    is Int -> editor.putInt(key, value)
                    is Long -> editor.putLong(key, value)
                    is Float -> editor.putFloat(key, value)
                    is String -> editor.putString(key, value)
                    is Set<*> -> editor.putStringSet(key, value.filterIsInstance<String>().toSet())
                }
            }
            assertTrue(editor.commit())
            assertEquals(values, prefs.all)
        }
        assertEquals(savedConfigEnabled, SenkoConfigPermissionStore.enabled.value)
    }

    private fun label(id: Int) = compose.activity.getString(id)
    private fun row(id: Int) = compose.onNodeWithText(label(id))
    private fun dialogRow(id: Int) = compose.onNode(hasText(label(id)) and hasAnyAncestor(isDialog()))
    private fun click(id: Int) { row(id).performScrollTo().performClick(); compose.waitForIdle() }
    private fun button(id: Int) { dialogRow(id).performClick(); compose.waitForIdle() }

    @Test fun actualPolicySelectionAndResetCancelThenConfirm() {
        OffloadPermissionManager.setLevel("calendar", PermissionLevel.BYPASS)
        SenkoConfigPermissionStore.setEnabled(false)
        compose.setContent { SenkoTheme { OffloadPermissionScreen(onBack = {}) } }
        click(R.string.perm_tool_calendar)
        dialogRow(R.string.perm_level_bypass).assertIsSelected()
        button(R.string.common_cancel)
        assertEquals(PermissionLevel.BYPASS, OffloadPermissionManager.getLevel("calendar"))
        click(R.string.perm_tool_calendar)
        button(R.string.perm_level_not_allowed)
        assertEquals(PermissionLevel.NOT_ALLOWED, OffloadPermissionManager.getLevel("calendar"))
        click(R.string.perm_tool_calendar)
        dialogRow(R.string.perm_level_not_allowed).assertIsSelected()
        button(R.string.common_cancel)
        click(R.string.perm_reset_all)
        button(R.string.common_cancel)
        assertEquals(PermissionLevel.NOT_ALLOWED, OffloadPermissionManager.getLevel("calendar"))
        assertFalse(SenkoConfigPermissionStore.enabled.value)
        click(R.string.perm_reset_all)
        button(R.string.perm_reset_confirm)
        // Restoring defaults: calendar has no stored choice, so it asks first.
        compose.waitUntil { OffloadPermissionManager.getLevel("calendar") == PermissionLevel.ASK_ONCE }
        assertTrue(SenkoConfigPermissionStore.enabled.value)
        click(R.string.perm_tool_calendar)
        dialogRow(R.string.perm_level_ask_once).assertIsSelected()
        button(R.string.common_cancel)
    }

    @Test fun actualExternalPolicyBurstRefreshesOpenChoice() {
        OffloadPermissionManager.setLevel("calendar", PermissionLevel.BYPASS)
        compose.setContent { SenkoTheme { OffloadPermissionScreen(onBack = {}) } }
        click(R.string.perm_tool_calendar)
        dialogRow(R.string.perm_level_bypass).assertIsSelected()
        compose.runOnIdle {
            repeat(130) { index ->
                OffloadPermissionManager.setLevel("calendar",
                    if (index % 2 == 0) PermissionLevel.ASK_ONCE else PermissionLevel.BYPASS)
            }
            OffloadPermissionManager.setLevel("calendar", PermissionLevel.NOT_ALLOWED)
        }
        compose.waitForIdle()
        dialogRow(R.string.perm_level_not_allowed).assertIsSelected()
        button(R.string.common_cancel)
    }

    @Test fun portugueseLargeTextPoliciesKeepReadableWidthAndWholeRowSelection() {
        val configuration = Configuration(compose.activity.resources.configuration).apply {
            setLocale(Locale.forLanguageTag("pt-BR"))
            fontScale = 2f
        }
        val localized = compose.activity.createConfigurationContext(configuration)
        fun word(id: Int) = localized.getString(id)
        val ask = word(R.string.perm_level_ask_once)
        val denied = word(R.string.perm_level_not_allowed)
        val description = word(R.string.office_slides_empty_message)
        val agentPolicy = word(R.string.perm_agent_policy)
        OffloadPermissionManager.setLevel("slides", PermissionLevel.ASK_ONCE)
        OffloadPermissionManager.setLevel("shizuku_cli", PermissionLevel.ASK_ONCE)
        compose.setContent {
            CompositionLocalProvider(
                LocalContext provides localized,
                LocalConfiguration provides configuration,
                LocalResources provides localized.resources,
                LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
            ) {
                SenkoTheme {
                    Box(Modifier.widthIn(max = 360.dp)) { OffloadPermissionScreen(onBack = {}) }
                }
            }
        }

        fun choice(id: Int) = compose.onNode(hasText(word(id)) and hasAnyAncestor(isDialog()))
        fun assertWholeText(node: SemanticsNodeInteraction): TextLayoutResult {
            val layouts = mutableListOf<TextLayoutResult>()
            node.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { assertTrue(it(layouts)) }
            return layouts.single().also { layout ->
                assertEquals(2f, layout.layoutInput.density.fontScale, 0f)
                // Text's integer size can round a fractional glyph extent down by less than a pixel.
                for (line in 0 until layout.lineCount) {
                    assertTrue("Localized text must fit: ${layout.layoutInput.text}; " +
                        "line=$line, right=${layout.getLineRight(line)}, width=${layout.size.width}",
                        layout.getLineLeft(line) >= -1f && layout.getLineRight(line) <= layout.size.width + 1f)
                    assertFalse(layout.isLineEllipsized(line))
                }
                assertTrue(layout.getLineBottom(layout.lineCount - 1) <= layout.size.height + 1f)
                assertEquals(layout.layoutInput.text.length, layout.getLineEnd(layout.lineCount - 1))
            }
        }

        // Exercise the observed long Slides description and the iconless integration policy.
        for ((tool, title, detail) in listOf(
            Triple("slides", "Slides", description),
            Triple("shizuku_cli", agentPolicy, null),
        )) {
            val policy = compose.onNode(hasText(title) and hasText(ask) and hasClickAction())
            policy.performScrollTo().assertHasClickAction()
            val rowId = policy.fetchSemanticsNode().id
            val rowIdentity = SemanticsMatcher("policy row $rowId") { it.id == rowId }
            fun text(value: String) = compose.onNode(
                hasText(value) and hasAnyAncestor(rowIdentity), useUnmergedTree = true,
            )
            val titleNode = text(title)
            val descriptionNode = detail?.let(::text)
            val valueNode = text(ask)
            val rowBounds = policy.getUnclippedBoundsInRoot()
            val rowWidth = (rowBounds.right - rowBounds.left).value
            for (node in listOfNotNull(titleNode, descriptionNode, valueNode)) assertWholeText(node)
            val readingNode = descriptionNode ?: titleNode
            val readingBounds = readingNode.getUnclippedBoundsInRoot()
            assertTrue("Labels must retain most of the row width at 200% text",
                (readingBounds.right - readingBounds.left).value > rowWidth * 0.6f)
            assertTrue("The policy value must follow the complete label and description",
                valueNode.getUnclippedBoundsInRoot().top >= readingNode.getUnclippedBoundsInRoot().bottom)
            assertEquals(titleNode.getUnclippedBoundsInRoot().left.value,
                valueNode.getUnclippedBoundsInRoot().left.value, 1f)
            compose.onAllNodes(hasAnyAncestor(rowIdentity) and hasClickAction(), useUnmergedTree = true)
                .assertCountEquals(0)

            // Both portions of the same accessible row must open its real policy dialog.
            titleNode.performScrollTo().performTouchInput { click() }
            compose.waitForIdle()
            choice(R.string.perm_level_ask_once).assertIsSelected()
            choice(R.string.common_cancel).performClick()
            assertEquals(PermissionLevel.ASK_ONCE, OffloadPermissionManager.getLevel(tool))
            valueNode.performScrollTo().performTouchInput { click() }
            choice(R.string.perm_level_not_allowed).performScrollTo().performClick()
            compose.waitForIdle()
            assertEquals(PermissionLevel.NOT_ALLOWED, OffloadPermissionManager.getLevel(tool))
            compose.onNode(hasText(title) and hasText(denied) and hasClickAction()).assertExists()
        }
    }

    @Test fun systemScreenHarnessVoiceToggleMarksPromptedAndClearCanCancel() {
        val context = compose.activity
        val prefs = context.getSharedPreferences("voice_correction_prefs", Context.MODE_PRIVATE)
        val enabledKey = "voiceCorrectionCollectionEnabled"
        val promptedKey = "voiceCorrectionCollectionPrompted"
        assertTrue(prefs.edit().remove(enabledKey).remove(promptedKey).commit())
        compose.setContent { SenkoTheme { SystemPermissionsScreen(onBack = {}) } }
        row(R.string.voice_correction_toggle).performScrollTo().assertIsOff()
        click(R.string.voice_correction_toggle)
        row(R.string.voice_correction_toggle).assertIsOn()
        assertTrue(VoiceCorrectionConsent.isEnabled(context))
        assertTrue(VoiceCorrectionConsent.hasPrompted(context))
        click(R.string.voice_correction_toggle)
        row(R.string.voice_correction_toggle).assertIsOff()
        assertFalse(VoiceCorrectionConsent.isEnabled(context))
        assertTrue(VoiceCorrectionConsent.hasPrompted(context))
        click(R.string.voice_correction_clear)
        button(R.string.voice_correction_consent_not_now)
        row(R.string.voice_correction_clear_title).assertDoesNotExist()
    }

    @Test fun overlayControlKeepsIntentAndUnsupportedLiveUpdatesKeepsStoredValue() {
        val events = mutableListOf<String>()
        val owner = object : BackgroundActivityOwner {
            override val taskNotificationsEnabled = MutableStateFlow(true)
            override val overlayWanted = MutableStateFlow(false)
            override val liveUpdatesEnabled = MutableStateFlow(true)
            override val environment = BackgroundEnvironment(true, false, "Other")
            override fun readGrants() = BackgroundGrants(false, false, false, false)
            override fun setTaskNotifications(value: Boolean) { taskNotificationsEnabled.value = value }
            override fun setOverlayWanted(value: Boolean) { events += "intent:$value"; overlayWanted.value = value }
            override fun setLiveUpdates(value: Boolean) { liveUpdatesEnabled.value = value }
            override fun openAppInfo() { events += "info" }
            override fun requestBatteryExemption() { events += "battery" }
            override fun openOemAutostart() { events += "oem" }
            override fun openNotificationSettings() { events += "notifications" }
            override fun openOverlaySettings(useActivityFallback: Boolean) { events += "grant:$useActivityFallback" }
        }
        compose.setContent {
            CompositionLocalProvider(LocalBackgroundActivityOwner provides owner) {
                SenkoTheme { BackgroundSettingsScreen(onBack = {}) }
            }
        }
        row(R.string.settings_bg_overlay).performScrollTo().assertIsOff()
        click(R.string.settings_bg_overlay)
        row(R.string.settings_bg_overlay).assertIsOn()
        assertEquals(listOf("grant:false", "intent:true"), events)
        row(R.string.bg_allow_overlay).performScrollTo().assertIsDisplayed()
        click(R.string.bg_allow_overlay)
        assertEquals("grant:true", events.last())
        row(R.string.settings_dynamic_island).performScrollTo().assertIsNotEnabled().assertIsOn()
        click(R.string.settings_bg_overlay)
        row(R.string.settings_bg_overlay).assertIsOff()
        row(R.string.bg_allow_overlay).assertDoesNotExist()
        assertEquals("intent:false", events.last())
        click(R.string.settings_task_notifications)
        row(R.string.settings_task_notifications).assertIsOff()
        assertFalse(owner.taskNotificationsEnabled.value)
    }

    /** Actual Compose controls with a controlled owner and real isolated SQLite DB. */
    @Test fun clearControlCancelRetainsAndConfirmClearsIsolatedDatabaseBeforeCleanup() {
        val context = compose.activity
        val consent = listOf("voice_correction_prefs").associateWith {
            context.getSharedPreferences(it, Context.MODE_PRIVATE).all.toMap()
        }
        val directory = File(context.cacheDir, "settings-clear-test-${UUID.randomUUID()}")
        assertTrue(directory.mkdir())
        val constructor = VoiceCorrectionDb::class.java.getDeclaredConstructor(File::class.java)
            .apply { isAccessible = true }
        val isolated = constructor.newInstance(File(directory, "isolated.db"))
        val handle = VoiceCorrectionDb::class.java.getDeclaredField("db")
            .apply { isAccessible = true }.get(isolated) as SQLiteDatabase
        val worker = Executors.newSingleThreadExecutor()
        val allowClear = CountDownLatch(1)
        val completed = CountDownLatch(1)
        val clears = AtomicInteger()
        val toasts = AtomicInteger()
        val tables = listOf("confusion_dictionary", "typed_vocabulary", "correction_events", "correction_meta")
        fun counts() = tables.associateWith { table ->
            handle.rawQuery("SELECT COUNT(*) FROM $table", null).use { it.moveToFirst(); it.getInt(0) }
        }
        try {
            handle.execSQL("INSERT INTO confusion_dictionary (id, original_phonetic_key, original_variants, corrected_term, locale, last_seen) VALUES ('fixture', 'fixture', '[]', 'fixture', 'en', 1)")
            handle.execSQL("INSERT INTO typed_vocabulary (id, term, phonetic_key, locale, last_seen) VALUES ('fixture', 'fixture', 'fixture', 'en', 1)")
            handle.execSQL("INSERT INTO correction_events (id, created_at, original, corrected, outcome) VALUES ('fixture', 1, 'fixture', 'fixture', 'fixture')")
            handle.execSQL("INSERT INTO correction_meta (key, value) VALUES ('fixture', 'keep-until-confirm')")
            assertEquals(tables.associateWith { 1 }, counts())
            val owner = object : PermissionSettingsOwner by AndroidPermissionSettingsOwner(context, showNote = {}) {
                override fun clearCorrection() {
                    clears.incrementAndGet()
                    worker.execute {
                        try {
                            check(allowClear.await(10, TimeUnit.SECONDS))
                            isolated.clearAll()
                        } finally { completed.countDown() }
                    }
                }
                override fun showCorrectionCleared() {
                    // Existing behavior presents immediately after scheduling the asynchronous deletion.
                    assertEquals(1, clears.get())
                    assertEquals(1L, completed.count)
                    toasts.incrementAndGet()
                }
            }
            compose.setContent {
                CompositionLocalProvider(LocalPermissionSettingsOwner provides owner) {
                    SenkoTheme { SystemPermissionsScreen(onBack = {}) }
                }
            }
            click(R.string.voice_correction_clear)
            button(R.string.voice_correction_consent_not_now)
            row(R.string.voice_correction_clear_title).assertDoesNotExist()
            assertEquals(0, clears.get())
            assertEquals(0, toasts.get())
            assertEquals(tables.associateWith { 1 }, counts())
            click(R.string.voice_correction_clear)
            button(R.string.voice_correction_clear)
            row(R.string.voice_correction_clear_title).assertDoesNotExist()
            assertEquals(1, clears.get())
            assertEquals(1, toasts.get())
            allowClear.countDown()
            assertTrue(completed.await(10, TimeUnit.SECONDS))
            assertEquals(tables.associateWith { 0 }, counts())
            consent.forEach { (name, before) ->
                assertEquals(before, context.getSharedPreferences(name, Context.MODE_PRIVATE).all)
            }
        } finally {
            allowClear.countDown()
            worker.shutdown()
            val finished = worker.awaitTermination(15, TimeUnit.SECONDS)
            if (finished) {
                handle.close()
                assertTrue(directory.deleteRecursively())
            }
            assertTrue("Isolated database worker must finish before closing/deleting its files", finished)
        }
    }
}
