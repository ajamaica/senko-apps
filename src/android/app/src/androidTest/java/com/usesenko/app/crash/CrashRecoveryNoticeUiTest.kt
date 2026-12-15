package com.usesenko.app.crash

import androidx.activity.ComponentActivity
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.assertion.ViewAssertions.matches
import androidx.test.espresso.matcher.RootMatchers.isDialog
import androidx.test.espresso.matcher.ViewMatchers.isDisplayed
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.test.ext.junit.rules.ActivityScenarioRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The crash-recovery dialog can send log files by email, through the share
 * sheet or into a file. Where the way is chosen it says what such files can
 * contain, in the words of the log page's share question. Nothing is sent.
 */
@RunWith(AndroidJUnit4::class)
class CrashRecoveryNoticeUiTest {
    @get:Rule val scenario = ActivityScenarioRule(ComponentActivity::class.java)

    @Test fun theDialogThatChoosesHowToSendSaysWhatTheFilesCanContain() {
        var chosen = 0
        var dismissed = 0
        scenario.scenario.onActivity { activity ->
            CrashRecoveryDialogs.method(activity, 2, { dismissed++ }) { chosen++ }
        }
        onView(withText(R.string.log_share_confirm_text)).inRoot(isDialog()).check(matches(isDisplayed()))
        for (way in listOf(R.string.crash_freq_method_email, R.string.crash_freq_method_share, R.string.crash_freq_method_save)) {
            onView(withText(way)).inRoot(isDialog()).check(matches(isDisplayed()))
        }
        // Reading the notice has chosen and dismissed nothing.
        assertEquals(0, chosen); assertEquals(0, dismissed)
    }
}
