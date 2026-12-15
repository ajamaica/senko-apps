package com.usesenko.app.media

import android.app.Activity
import android.graphics.Color
import android.os.ParcelFileDescriptor
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.images.ui.ImagesActivity
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.getAppearancePrefs
import com.usesenko.app.videos.VideosActivity
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Photos and Videos follow Settings › Appearance like Slides and Sheets (DeckActivity, SheetsActivity): with the app set
 * to Dark on a light system (and Light on a dark one) the editor's window is drawn in that theme. Found by phase 4's
 * screenshot pass (Task 10): both activities used the system's theme only.
 */
@RunWith(AndroidJUnit4::class)
class MediaActivityThemeTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private var themeMode = 0
    private var night = ""

    private fun shell(command: String) =
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).bufferedReader().use { it.readText() }

    @Before fun setUp() {
        themeMode = getAppearancePrefs(context).getInt(KEY_THEME_MODE, 0)
        night = shell("cmd uimode night").substringAfter(":").trim()
    }

    @After fun tearDown() {
        getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, themeMode).commit()
        shell("cmd uimode night ${if (night == "yes") "yes" else "no"}")
    }

    /** The luminance (0…1) of the screen's middle column, a little below the top bar: the list's background. */
    private fun backgroundLuminance(): Float {
        Thread.sleep(2_000)
        instrumentation.waitForIdleSync()
        val shot = instrumentation.uiAutomation.takeScreenshot() ?: error("no screenshot")
        val samples = (1..9).map { shot.getPixel(shot.width / 2, shot.height * (40 + it * 5) / 100) }
        return samples.map { Color.luminance(it) }.sorted()[samples.size / 2]
    }

    private fun <A : Activity> check(activity: Class<A>, name: String) {
        for ((system, app, dark) in listOf(Triple("no", 2, true), Triple("yes", 1, false))) {
            shell("cmd uimode night $system")
            getAppearancePrefs(context).edit().putInt(KEY_THEME_MODE, app).commit()
            ActivityScenario.launch(activity).use {
                val luminance = backgroundLuminance()
                if (dark) assertTrue("$name in the app's Dark on a light system: luminance $luminance", luminance < 0.25f)
                else assertTrue("$name in the app's Light on a dark system: luminance $luminance", luminance > 0.6f)
            }
        }
    }

    @Test fun photosFollowsTheAppTheme() = check(ImagesActivity::class.java, "Photos")

    @Test fun videosFollowsTheAppTheme() = check(VideosActivity::class.java, "Videos")
}
