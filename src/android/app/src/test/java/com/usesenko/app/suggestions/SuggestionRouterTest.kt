package com.usesenko.app.suggestions

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Cloud
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.ui.sessions.HomeTask
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId

class SuggestionRouterTest {
    private val agenda = HomeTask("agenda", "Calendar", 1, Icons.Outlined.Cloud, "Show my upcoming calendar events for today.", 2)
    private val tasks = mapOf("agenda" to agenda)

    private fun route(
        kind: String, task: String? = null, session: String? = null,
        sessions: Set<String> = emptySet(), usual: Pair<Int, Int>? = null,
    ) = SuggestionRouter.route(
        DeepLinkAction.Suggestion(kind, task, session, at = 1L),
        task = tasks::get, sessionExists = sessions::contains, usual = usual, label = { "Check my schedule" },
    )

    private val mexicoCity = ZoneId.of("America/Mexico_City")

    /** Wednesday 2026-11-25, 20:00 in Mexico City. */
    private val briefFireAt = LocalDateTime.of(2026, 11, 25, 20, 0).atZone(mexicoCity).toInstant().toEpochMilli()

    @Test fun briefSendsTheBriefPrompt() {
        assertEquals(
            SuggestionRoute.SendNewChat(
                "Prepare a short brief of my calendar events for Thursday, 2026-11-26: times, places, and anything I should get ready."),
            SuggestionRouter.route(
                DeepLinkAction.Suggestion("tomorrow-brief", null, null, at = briefFireAt),
                task = tasks::get, sessionExists = { false }, usual = null, label = { "" }, zone = mexicoCity,
            ),
        )
    }

    @Test fun briefPromptNamesTheDayAfterTheFireTimeNotTheTapDay() {
        // Fired Wednesday 20:00; tapped Thursday morning, the brief is still about Thursday.
        assertEquals(
            "Prepare a short brief of my calendar events for Thursday, 2026-11-26: times, places, and anything I should get ready.",
            SuggestionCopy.briefPrompt(briefFireAt, mexicoCity),
        )
        // 23:30 on the last day of a month still names the next day in the device's zone.
        val late = LocalDateTime.of(2026, 11, 30, 23, 30).atZone(mexicoCity).toInstant().toEpochMilli()
        assertEquals(
            "Prepare a short brief of my calendar events for Tuesday, 2026-12-01: times, places, and anything I should get ready.",
            SuggestionCopy.briefPrompt(late, mexicoCity),
        )
    }

    @Test fun followUpDraftsAndNeverSends() {
        fun follow(topic: String?) = SuggestionRouter.route(
            DeepLinkAction.Suggestion("follow-up", topic, null, at = 1L), task = tasks::get, sessionExists = { false },
            usual = null, label = { "" }, followUpPrompt = mapOf("trip" to "Make a packing list")::get)
        assertEquals(SuggestionRoute.DraftNewChat("Make a packing list"), follow("trip"))
        assertEquals(SuggestionRoute.Home, follow("gone"))
        assertEquals(SuggestionRoute.Home, follow(null))
    }

    @Test fun tryThisDraftsTheTasksPrompt() {
        assertEquals(SuggestionRoute.DraftNewChat(agenda.prompt), route("try-this", task = "agenda"))
    }

    @Test fun pickUpOpensTheSessionWhenItExists() {
        assertEquals(SuggestionRoute.OpenSession("s1"), route("pick-up", session = "s1", sessions = setOf("s1")))
    }

    @Test fun makeRoutineOpensTheEditorAtTheUsualTime() {
        assertEquals(
            SuggestionRoute.RoutineEditor("Check my schedule", agenda.prompt, 8, 15),
            route("make-routine", task = "agenda", usual = 8 to 15),
        )
    }

    @Test fun makeRoutineWithoutAUsualTimeIsNineOClock() {
        assertEquals(
            SuggestionRoute.RoutineEditor("Check my schedule", agenda.prompt, 9, 0),
            route("make-routine", task = "agenda"),
        )
    }

    @Test fun aTargetThatIsGoneRoutesHome() {
        assertEquals(SuggestionRoute.Home, route("try-this", task = "gone"))
        assertEquals(SuggestionRoute.Home, route("try-this"))
        assertEquals(SuggestionRoute.Home, route("make-routine", task = "gone"))
        assertEquals(SuggestionRoute.Home, route("make-routine"))
        assertEquals(SuggestionRoute.Home, route("pick-up", session = "deleted", sessions = setOf("s1")))
        assertEquals(SuggestionRoute.Home, route("pick-up"))
    }

    @Test fun anUnknownKindRoutesHome() {
        assertEquals(SuggestionRoute.Home, route("nope"))
    }
}
