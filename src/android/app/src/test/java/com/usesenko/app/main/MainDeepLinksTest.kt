package com.usesenko.app.main

import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.deeplink.DeepLinkCoordinator
import com.usesenko.app.suggestions.SessionSource
import com.usesenko.app.suggestions.SuggestionRoute
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.screen.DraftIntake
import com.usesenko.app.ui.navigation.Routes
import com.usesenko.app.ui.scheduled.TaskEditorPrefill
import com.usesenko.app.webhooks.WebhookNotices
import com.usesenko.app.webhooks.WebhookOrigin
import com.usesenko.app.webhooks.WebhookRoute
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class MainDeepLinksTest {
    private val opened = mutableListOf<Pair<String, LinkStack>>()
    private var alarms = 0

    // Voice and camera go through AppLock, whose scope needs a main dispatcher.
    @Before fun provideMain() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @After fun releaseMain() = Dispatchers.resetMain()

    private fun follow(action: DeepLinkAction, route: SuggestionRoute = SuggestionRoute.Home) =
        MainDeepLinks.follow(action, open = { r, stack -> opened += r to stack }, showAlarms = { alarms++ }, suggestion = { route })

    private val suggestion = DeepLinkAction.Suggestion("tomorrow-brief", null, null, 1L)

    @Test fun `a group chat invitation opens the join sheet over the screen that is up`() {
        val joined = mutableListOf<String>()
        MainDeepLinks.follow(DeepLinkAction.JoinGroupChat("g_code"), open = { r, stack -> opened += r to stack }, showAlarms = { alarms++ },
            joinGroupChat = { joined += it })
        assertEquals(listOf("g_code"), joined)
        assertTrue(opened.isEmpty())
    }

    @Test fun `a fresh launch link wins over a restored chat`() {
        assertEquals(
            DeepLinkAction.NewChat,
            MainDeepLinks.launchAction(DeepLinkAction.NewChat, restoredChatSessionId = "saved"),
        )
    }

    @Test fun `a recreation opens the saved chat and replays nothing`() {
        assertEquals(
            DeepLinkAction.OpenSession("saved"),
            MainDeepLinks.launchAction(freshLaunch = null, restoredChatSessionId = "saved"),
        )
    }

    @Test fun `an unknown link falls back to the saved chat`() {
        assertEquals(
            DeepLinkAction.OpenSession("saved"),
            MainDeepLinks.launchAction(DeepLinkAction.Unknown, restoredChatSessionId = "saved"),
        )
    }

    @Test fun `nothing to open stays unknown`() {
        assertEquals(DeepLinkAction.Unknown, MainDeepLinks.launchAction(null, null))
    }

    @Test fun `a session keeps one copy above home`() {
        follow(DeepLinkAction.OpenSession("one"))
        assertEquals(listOf(Routes.chat("one") to LinkStack.SAVED_CHAT), opened)
    }

    @Test fun `an html preview uses the session's stack so a repeat cannot duplicate it`() {
        follow(DeepLinkAction.OpenHtmlPreview("one", "/browser/a.html", "Title"))
        assertEquals(listOf(Routes.chat("one") to LinkStack.SAVED_CHAT), opened)
        val pending = DeepLinkCoordinator.consumePendingHtmlPreview()
        assertEquals(DeepLinkCoordinator.HtmlPreview("one", "/browser/a.html", "Title"), pending)
    }

    @Test fun `an artifact goes pending and lands on home`() {
        follow(DeepLinkAction.OpenArtifact("pin"))
        assertEquals(listOf(Routes.SESSION_LIST to LinkStack.SINGLE_TOP), opened)
        assertEquals("pin", DeepLinkCoordinator.pendingArtifact.value?.first)
        DeepLinkCoordinator.consumeArtifact()
    }

    @Test fun `an environment variable goes pending before the screen opens`() {
        follow(DeepLinkAction.CreateEnvironmentVariable("KEY", "value", "note"))
        assertEquals(listOf(Routes.ENV_VARS to LinkStack.PUSH), opened)
        assertEquals(
            DeepLinkCoordinator.EnvVarCreate("KEY", "value", "note"),
            DeepLinkCoordinator.consumePendingEnvVarCreate(),
        )
    }

    @Test fun `a new chat opens a fresh draft`() {
        follow(DeepLinkAction.NewChat)
        follow(DeepLinkAction.NewChat)
        assertEquals(2, opened.map { it.first }.toSet().size)
        assertTrue(opened.all { (route, stack) -> route.startsWith("chat/__new__") && stack == LinkStack.DRAFT })
        assertNull(DeepLinkCoordinator.pendingChatAction.value)
    }

    @Test fun `a voice chat addresses its action to the draft it opens`() {
        follow(DeepLinkAction.NewVoiceChat)
        val pending = DeepLinkCoordinator.consumePendingChatAction()
        assertEquals(DeepLinkCoordinator.ChatAction.START_VOICE, pending?.action)
        assertEquals(Routes.chat(pending!!.sessionId), opened.single().first)
    }

    @Test fun `settings links push their own route`() {
        follow(DeepLinkAction.OpenSettingsScreen(Routes.SETTINGS))
        follow(DeepLinkAction.OpenPermissionSettings)
        assertEquals(
            listOf(Routes.SETTINGS to LinkStack.PUSH, Routes.PERMISSIONS to LinkStack.PUSH),
            opened,
        )
    }

    @Test fun `the alarm list leaves the app and opens nothing here`() {
        follow(DeepLinkAction.OpenAlarmList)
        assertEquals(1, alarms)
        assertTrue(opened.isEmpty())
    }

    @Test fun `share and unknown do nothing`() {
        follow(DeepLinkAction.OpenShare)
        follow(DeepLinkAction.Unknown)
        assertTrue(opened.isEmpty())
    }

    @Test fun aSuggestionToSendOpensADraftThatSendsOnArrival() {
        follow(suggestion, SuggestionRoute.SendNewChat("brief"))
        val (route, stack) = opened.single()
        assertEquals(LinkStack.DRAFT, stack)
        assertTrue(route.startsWith("chat/__new__"))
        val transfer = ChatViewModelStore.consumePendingTransfer(route.removePrefix("chat/"))
        assertEquals("brief", transfer?.inputText)
        assertEquals(true, transfer?.sendOnArrival)
        assertEquals(SessionSource.NUDGE, transfer?.source)
    }

    @Test fun aSuggestionToDraftFillsTheComposerAndStillTagsTheChat() {
        follow(suggestion, SuggestionRoute.DraftNewChat("try this"))
        val transfer = ChatViewModelStore.consumePendingTransfer(opened.single().first.removePrefix("chat/"))
        assertEquals("try this", transfer?.inputText)
        assertEquals(false, transfer?.sendOnArrival)
        assertEquals(SessionSource.NUDGE, transfer?.source)
    }

    @Test fun aSuggestionToAChatUsesTheSavedChatStack() {
        follow(suggestion, SuggestionRoute.OpenSession("one"))
        assertEquals(listOf(Routes.chat("one") to LinkStack.SAVED_CHAT), opened)
    }

    @Test fun aRoutineSuggestionPrefillsTheNewTaskEditor() {
        TaskEditorPrefill.pending = null
        follow(suggestion, SuggestionRoute.RoutineEditor("Check my schedule", "Show my events.", 8, 15))
        assertEquals(listOf(Routes.scheduledTaskEdit() to LinkStack.PUSH), opened)
        val task = TaskEditorPrefill.take()
        assertEquals(Triple("Check my schedule", 8, 15), Triple(task?.label, task?.timeOfDayHour, task?.timeOfDayMinute))
        assertEquals("Show my events.", task?.prompt)
        assertEquals(com.usesenko.app.scheduled.ScheduledRepeatMode.DAILY, task?.repeatMode)
        assertNull("taken exactly once", TaskEditorPrefill.take())
    }

    @Test fun aSuggestionWhoseTargetIsGoneOpensHomeAndSendsNothing() {
        val slot = ChatViewModelStore::class.java.getDeclaredField("pendingTransfer").apply { isAccessible = true }
        slot.set(ChatViewModelStore, null)
        follow(suggestion, SuggestionRoute.Home)
        assertEquals(listOf(Routes.SESSION_LIST to LinkStack.HOME), opened)
        assertNull("nothing stashed for any chat", slot.get(ChatViewModelStore))
        assertNull(TaskEditorPrefill.pending)
    }

    @Test fun sendingOnArrivalKeepsAttachmentsAndTheNote() {
        assertEquals(
            listOf(DraftIntake.SendStep.Attach("file"), DraftIntake.SendStep.Note("note"), DraftIntake.SendStep.Send("text")),
            DraftIntake.sendSteps(listOf("file"), "note", "text"),
        )
        assertEquals(listOf(DraftIntake.SendStep.Send("text")), DraftIntake.sendSteps(emptyList<String>(), null, "text"))
    }

    @Test fun aLinkDraftCarriesTheNoteAndTheEventToItsChat() {
        val route = DeepLinkCoordinator.promptDraftRoute(
            "run", sendOnArrival = true, source = SessionSource.AUTOMATION,
            sourceNote = "note", webhookEventId = "event", webhookTaskId = "task",
        )
        val transfer = ChatViewModelStore.consumePendingTransfer(route.removePrefix("chat/"))
        assertEquals(listOf("note", "event", "task"), listOf(transfer?.sourceNote, transfer?.webhookEventId, transfer?.webhookTaskId))
    }

    @Test fun aMovedDraftTakesItsNoteAndEventWithIt() {
        val moved = ChatViewModelStore.PendingTransfer.moved(
            "run", emptyList(), "target", "note", WebhookOrigin("event", "task", "note"),
        )
        assertEquals(
            listOf("run", "target", "note", "event", "task"),
            listOf(moved.inputText, moved.targetId, moved.sourceNote, moved.webhookEventId, moved.webhookTaskId),
        )
        val plain = ChatViewModelStore.PendingTransfer.moved("run", emptyList(), "target", null, null)
        assertEquals(listOf(null, null, null), listOf(plain.sourceNote, plain.webhookEventId, plain.webhookTaskId))
    }

    private val webhook = DeepLinkAction.Webhook("hook", "event")

    private fun followWebhook(route: WebhookRoute) =
        MainDeepLinks.follow(webhook, open = { r, stack -> opened += r to stack }, showAlarms = { alarms++ }, webhook = { route })

    @Test fun anEventTapOpensItsDraftOrItsChat() {
        followWebhook(WebhookRoute.Draft("chat/__new__x"))
        followWebhook(WebhookRoute.Session("one"))
        assertEquals(listOf("chat/__new__x" to LinkStack.DRAFT, Routes.chat("one") to LinkStack.SAVED_CHAT), opened)
    }

    @Test fun anEventThatCannotRunSaysSoOnTheTasksScreen() {
        followWebhook(WebhookRoute.Notice(WebhookNotices.Kind.EXPIRED))
        assertEquals(listOf(Routes.SCHEDULED_TASKS to LinkStack.SINGLE_TOP), opened)
        assertEquals(WebhookNotices.Kind.EXPIRED, WebhookNotices.take())
        assertNull(WebhookNotices.take())
    }

    @Test fun anIgnoredEventLinkDoesNothing() {
        followWebhook(WebhookRoute.Ignore)
        assertTrue(opened.isEmpty())
        assertNull(WebhookNotices.take())
    }
}

