package com.usesenko.app.offload

import android.app.Notification
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.drawable.Icon
import androidx.core.content.ContextCompat
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NotificationActionsDeviceTest {
    private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext
    private val broadcast = "com.usesenko.app.test.NOTIFICATION_ACTION"
    private val received = CountDownLatch(1)
    @Volatile private var delivered: Intent? = null
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            delivered = intent
            received.countDown()
        }
    }

    @Before fun register() {
        ContextCompat.registerReceiver(context, receiver, IntentFilter(broadcast), ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    @After fun unregister() = context.unregisterReceiver(receiver)

    private fun action(title: String, input: RemoteInput?): Notification.Action {
        val intent = Intent(broadcast).setPackage(context.packageName)
        // Mutable, as a messaging app's must be: the reply is filled in by the sender.
        val pending = PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return Notification.Action.Builder(Icon.createWithResource(context, R.drawable.widget_compose), title, pending)
            .apply { input?.let(::addRemoteInput) }
            .build()
    }

    private fun builder() = Notification.Builder(context, "test").setSmallIcon(R.drawable.widget_compose)

    @Test fun replyTextReachesTheApp() {
        val input = RemoteInput.Builder("reply_text").setLabel("Reply").build()
        val notification = builder().addAction(action("Archive", null)).addAction(action("Reply", input)).build()

        val actions = NotificationActions.of(notification)
        val index = NotificationActions.replyIndex(actions.map(NotificationActions::info), null)
        assertEquals(1, index)
        NotificationActions.send(context, actions[1], "On my way")

        assertTrue(received.await(5, TimeUnit.SECONDS))
        assertEquals("On my way", RemoteInput.getResultsFromIntent(delivered!!)?.getCharSequence("reply_text")?.toString())
    }

    @Test fun plainActionCarriesNoText() {
        val notification = builder().addAction(action("Archive", null)).build()

        NotificationActions.send(context, NotificationActions.of(notification).single(), null)

        assertTrue(received.await(5, TimeUnit.SECONDS))
        assertNull(RemoteInput.getResultsFromIntent(delivered!!))
    }

    @Test fun findsReplyActionsKeptForWatches() {
        val input = RemoteInput.Builder("reply_text").setLabel("Reply").build()
        val watch = Notification.WearableExtender().addAction(action("Reply", input))
        val notification = builder().addAction(action("Mark read", null)).extend(watch).build()

        val infos = NotificationActions.of(notification).map(NotificationActions::info)
        assertEquals(listOf("Mark read", "Reply"), infos.map { it.title })
        assertEquals(1, NotificationActions.replyIndex(infos, null))
    }

    @Test fun immutableActionsCannotCarryAReply() {
        val pending = PendingIntent.getBroadcast(
            context, 1, Intent(broadcast).setPackage(context.packageName), PendingIntent.FLAG_IMMUTABLE,
        )
        val action = Notification.Action.Builder(Icon.createWithResource(context, R.drawable.widget_compose), "Reply", pending)
            .addRemoteInput(RemoteInput.Builder("reply_text").setLabel("Reply").build())
            .build()

        assertFalse(NotificationActions.info(action).acceptsText)
    }

    @Test fun choiceOnlyInputsDoNotCountAsReplies() {
        val input = RemoteInput.Builder("choice").setChoices(arrayOf("Yes", "No")).setAllowFreeFormInput(false).build()
        val notification = builder().addAction(action("Answer", input)).build()

        assertNull(NotificationActions.replyIndex(NotificationActions.of(notification).map(NotificationActions::info), null))
    }
}
