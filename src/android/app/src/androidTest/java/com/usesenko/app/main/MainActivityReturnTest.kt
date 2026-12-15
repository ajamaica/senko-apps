package com.usesenko.app.main

import android.app.Instrumentation
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.ComponentActivity
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import com.usesenko.app.MainActivity
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.ui.settings.KEY_LAUNCH_SESSION
import com.usesenko.app.ui.settings.getAppearancePrefs
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Pins the real lifecycle: the "new chat" return, and a recreation that must not replay the
 * launch link. Uses the blank ComponentActivity that ui-test-manifest declares as the "picker".
 */
@RunWith(AndroidJUnit4::class)
class MainActivityReturnTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context: Context get() = instrumentation.targetContext
    private var savedPreference: Int? = null

    @Before fun chooseNewChatOnReturn() {
        val prefs = getAppearancePrefs(context)
        savedPreference = if (prefs.contains(KEY_LAUNCH_SESSION)) prefs.getInt(KEY_LAUNCH_SESSION, 3) else null
        prefs.edit().putInt(KEY_LAUNCH_SESSION, 2).commit()
    }

    @After fun restorePreference() {
        val editor = getAppearancePrefs(context).edit()
        savedPreference?.let { editor.putInt(KEY_LAUNCH_SESSION, it) } ?: editor.remove(KEY_LAUNCH_SESSION)
        editor.commit()
    }

    private fun launch(link: String): ActivityScenario<MainActivity> =
        ActivityScenario.launch(Intent(Intent.ACTION_VIEW, Uri.parse(link), context, MainActivity::class.java))

    private fun ActivityScenario<MainActivity>.chatId(): String? {
        var id: String? = null
        onActivity { id = it.currentChatSessionId }
        return id
    }

    private fun waitUntil(what: String, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + 15_000
        while (!condition()) {
            assertTrue("Timed out waiting for $what", System.currentTimeMillis() < deadline)
            Thread.sleep(50)
        }
    }

    private fun stageOf(activity: MainActivity): Stage? {
        var stage: Stage? = null
        instrumentation.runOnMainSync { stage = ActivityLifecycleMonitorRegistry.getInstance().getLifecycleStageOf(activity) }
        return stage
    }

    /** Leaves for a real Activity for result, waits until MainActivity stops, and comes back. */
    private fun returnFromPicker(scenario: ActivityScenario<MainActivity>) {
        val monitor = Instrumentation.ActivityMonitor(ComponentActivity::class.java.name, null, false)
        instrumentation.addMonitor(monitor)
        lateinit var main: MainActivity
        scenario.onActivity { activity ->
            main = activity
            activity.activityResultRegistry.register(
                "return-test",
                androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult(),
            ) { }.launch(Intent(activity, ComponentActivity::class.java))
        }
        val picker = instrumentation.waitForMonitorWithTimeout(monitor, 15_000)
        instrumentation.removeMonitor(monitor)
        waitUntil("MainActivity to stop") { stageOf(main) == Stage.STOPPED }
        instrumentation.runOnMainSync { picker.finish() }
        waitUntil("MainActivity to resume") { stageOf(main) == Stage.RESUMED }
    }

    @Test fun returningFromRecentsOpensANewChat() {
        launch("senko://session/return-test-recents").use { scenario ->
            waitUntil("the linked chat") { scenario.chatId() == "return-test-recents" }
            scenario.moveToState(androidx.lifecycle.Lifecycle.State.CREATED)
            scenario.moveToState(androidx.lifecycle.Lifecycle.State.RESUMED)
            waitUntil("a new chat") { scenario.chatId()?.startsWith("__new__") == true }
        }
    }

    @Test fun returningFromAPickerKeepsTheChat() {
        launch("senko://session/return-test-picker").use { scenario ->
            waitUntil("the linked chat") { scenario.chatId() == "return-test-picker" }
            returnFromPicker(scenario)
            Thread.sleep(1_000)
            assertEquals("return-test-picker", scenario.chatId())
        }
    }

    @Test fun recreationDoesNotReplayTheLaunchLink() {
        launch("senko://action/new_chat").use { scenario ->
            waitUntil("the draft") { scenario.chatId() != null }
            val draft = scenario.chatId()!!
            scenario.onActivity { assertEquals(DeepLinkAction.NewChat, it.launchAction) }
            scenario.recreate()
            scenario.onActivity { assertEquals(DeepLinkAction.OpenSession(draft), it.launchAction) }
            waitUntil("the restored chat") { scenario.chatId() != null }
            assertEquals(draft, scenario.chatId())
        }
    }
}
