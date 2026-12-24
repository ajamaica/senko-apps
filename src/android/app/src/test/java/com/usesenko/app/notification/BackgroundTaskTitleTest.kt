package com.usesenko.app.notification

import com.usesenko.app.suggestions.SessionSource
import org.junit.Assert.assertEquals
import org.junit.Test

class BackgroundTaskTitleTest {
    @Test fun aChatStartedByAWebhookKeepsItsTitleOffTheLockScreen() {
        assertEquals(null, BackgroundTaskNotifier.shownTitle("Payload words", SessionSource.AUTOMATION))
        assertEquals("Trip plans", BackgroundTaskNotifier.shownTitle("Trip plans", null))
        assertEquals("Daily report", BackgroundTaskNotifier.shownTitle("Daily report", SessionSource.SCHEDULED))
        assertEquals(null, BackgroundTaskNotifier.shownTitle(" ", null))
    }
}
