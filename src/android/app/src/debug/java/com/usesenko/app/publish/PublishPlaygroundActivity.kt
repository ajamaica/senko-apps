package com.usesenko.app.publish

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.Alignment
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.ui.Modifier
import com.usesenko.app.ui.theme.SenkoTheme

/**
 * Debug builds only. Shows a publish screen with made-up data, so each state can be looked at and
 * screenshotted without an account, a subscription or a backend:
 *
 *   adb shell am start -n com.usesenko.app/.publish.PublishPlaygroundActivity --es show sheet-publish [--es theme dark]
 *
 * `show`: sheet-publish, sheet-terms, sheet-replace, sheet-delete, list, list-menu (the first row's
 * More menu open), list-empty, list-no-subscription, list-unavailable, list-loading, home (Home's
 * "On the web" section), preview-working, preview-done, preview-updated, preview-copied, preview-failed.
 * Nothing here publishes anything: the buttons do nothing.
 */
class PublishPlaygroundActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val show = intent.getStringExtra("show") ?: "list"
        val dark = intent.getStringExtra("theme") == "dark"
        setContent {
            SenkoTheme(darkTheme = dark) {
                Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                    when {
                        show.startsWith("sheet-") -> PublishConsentSheet(request(show)) { finish() }
                        show.startsWith("preview-") -> Box(Modifier.fillMaxSize().statusBarsPadding()) {
                            PublishStatusBar(
                                preview(show), copied = show == "preview-copied",
                                onOpen = {}, onCopy = {}, onShare = {}, onRetry = {}, onClose = ::finish,
                            )
                        }
                        // Home's own gutter and width cap, so the section sits as it does there.
                        show == "home" -> Box(Modifier.fillMaxSize().statusBarsPadding(), contentAlignment = Alignment.TopCenter) {
                            // A host, so the section's notes show here as on Home.
                            val notes = com.usesenko.app.ui.components.rememberSenkoPassingNoteState()
                            Column(Modifier.widthIn(max = 680.dp).padding(horizontal = 22.dp).padding(top = 24.dp)) {
                                HomePublishedAppsSection(homeApps(), notes, onViewAll = {}, onOpen = {})
                            }
                            com.usesenko.app.ui.components.SenkoPassingNoteHost(notes, Modifier.align(Alignment.BottomCenter))
                        }
                        else -> list(show).let { state ->
                            PublishedAppsContent(
                                state, busy = setOf("3"), errors = mapOf("2" to "This app is being published. Try again shortly."),
                                refreshing = false, onBack = ::finish, onRefresh = {}, onPause = {}, onResume = {}, onDelete = {},
                                menuOpenFor = if (show == "list-menu") "1" else null,
                            )
                        }
                    }
                }
            }
        }
    }

    private fun request(show: String): PublishConsentRequest {
        val kind = when (show) {
            "sheet-delete" -> PublishConsentRequest.Kind.DELETE
            "sheet-replace" -> PublishConsentRequest.Kind.REPLACE
            else -> PublishConsentRequest.Kind.PUBLISH
        }
        return PublishConsentRequest(
            kind = kind, name = "Trip planner", folder = "/var/senko/workspace/trip-planner",
            url = if (kind == PublishConsentRequest.Kind.PUBLISH) null else "https://trip-planner-abc234.senko.website",
            files = 12, bytes = 348_160, showsTerms = show == "sheet-terms", key = show,
        )
    }

    private fun list(show: String): PublishedAppsModel.State = when (show) {
        "list-empty" -> PublishedAppsModel.State.Loaded(emptyList(), 10, true)
        "list-no-subscription" -> PublishedAppsModel.State.NoSubscription
        "list-unavailable" -> PublishedAppsModel.State.Unavailable("Publishing is not available right now.")
        "list-loading" -> PublishedAppsModel.State.Loading
        else -> PublishedAppsModel.State.Loaded(
            listOf(
                PublishedAppsModel.App("1", "Trip planner", "https://trip-planner-abc234.senko.website", PublishedAppsModel.Status.LIVE),
                PublishedAppsModel.App("2", "Guest book for the wedding of Alexandra and Maximilian in Lisbon, June", "https://guest-book-for-the-wedding-of-alexandra-and-maximilian-xk29qd.senko.website", PublishedAppsModel.Status.PAUSED),
                PublishedAppsModel.App("3", "Habit tracker", "https://habit-tracker-p7m2ka.senko.website", PublishedAppsModel.Status.PLAN_ENDED),
                PublishedAppsModel.App("4", "Free prizes", "https://free-prizes-zz81ab.senko.website", PublishedAppsModel.Status.TAKEN_DOWN),
                PublishedAppsModel.App("5", "Draft", null, PublishedAppsModel.Status.LIVE),
            ),
            limit = 10, canPublish = true,
        )
    }

    /** Three apps, the second paused; a fourth that Home leaves behind "View all". */
    private fun homeApps() = listOf(
        PublishedAppsModel.App("1", "Trip planner", "https://trip-planner-abc234.senko.website", PublishedAppsModel.Status.LIVE),
        PublishedAppsModel.App("2", "Guest book for the wedding of Alexandra and Maximilian in Lisbon, June", "https://guest-book-for-the-wedding-of-alexandra-and-maximilian-xk29qd.senko.website", PublishedAppsModel.Status.PAUSED),
        PublishedAppsModel.App("3", "Habit tracker", "https://habit-tracker-p7m2ka.senko.website", PublishedAppsModel.Status.LIVE),
        PublishedAppsModel.App("4", "Recipe box", "https://recipe-box-q1w2e3.senko.website", PublishedAppsModel.Status.LIVE),
    )

    private fun preview(show: String): PublishFromPreview.State = when (show) {
        "preview-done", "preview-copied" -> PublishFromPreview.State.Done("https://trip-planner-abc234.senko.website")
        "preview-updated" -> PublishFromPreview.State.Done("https://trip-planner-abc234.senko.website", updated = true)
        "preview-failed" -> PublishFromPreview.State.Failed("worker.js may import only from \"cloudflare:workers\".", published = false)
        else -> PublishFromPreview.State.Working(updating = false)
    }
}
