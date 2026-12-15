package com.usesenko.app.share

import android.app.Activity
import android.app.Instrumentation
import android.content.Context
import android.content.Intent
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.MainActivity
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** No frozen suite covers PROCESS_TEXT: it was added after they were frozen. */
@RunWith(AndroidJUnit4::class)
class ShareReceiverProcessTextTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context: Context get() = instrumentation.targetContext
    private lateinit var appOpens: Instrumentation.ActivityMonitor

    @Before fun catchTheHandOff() {
        SharedShareStore.clearPendingShare(context)
        appOpens = Instrumentation.ActivityMonitor(
            MainActivity::class.java.name,
            Instrumentation.ActivityResult(Activity.RESULT_OK, null),
            true,
        )
        instrumentation.addMonitor(appOpens)
    }

    @After fun clean() {
        instrumentation.removeMonitor(appOpens)
        SharedShareStore.clearPendingShare(context)
    }

    private fun select(text: String) {
        context.startActivity(
            Intent(context, ShareReceiverActivity::class.java)
                .setAction(Intent.ACTION_PROCESS_TEXT)
                .setType("text/plain")
                .putExtra(Intent.EXTRA_PROCESS_TEXT, text)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        val deadline = System.currentTimeMillis() + 15_000
        while (appOpens.hits == 0) {
            assertTrue("Senko never opened", System.currentTimeMillis() < deadline)
            Thread.sleep(50)
        }
    }

    @Test fun selectedTextLandsInlineAndIsNotSent() {
        select("selected words")
        val items = SharedShareStore.loadPendingShare(context)?.items
        assertEquals(
            listOf(PendingShare.Item(PendingShare.Item.Kind.INLINE_TEXT, "selected words")),
            items,
        )
        assertEquals("one hand-off, with nothing else started", 1, appOpens.hits)
    }

    @Test fun aBlankSelectionOpensTheAppWithNoShare() {
        select("   ")
        assertNull(SharedShareStore.loadPendingShare(context))
        assertEquals(1, appOpens.hits)
    }
}
