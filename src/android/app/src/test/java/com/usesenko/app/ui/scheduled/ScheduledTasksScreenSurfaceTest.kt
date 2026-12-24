package com.usesenko.app.ui.scheduled

import org.junit.Assert.assertEquals
import org.junit.Test

/** The scheduled task list takes only the callbacks it uses (tail-screens known bug 4). */
class ScheduledTasksScreenSurfaceTest {
    @Test fun theTaskListTakesBackEditRunsAndWebhookEditAndNoSessionCallbackItNeverCalls() {
        val screen = Class.forName("com.usesenko.app.ui.scheduled.ScheduledTasksScreenKt").declaredMethods
            .single { it.name == "ScheduledTasksScreen" }
        val own = screen.parameterTypes.map { it.simpleName }.takeWhile { it != "Composer" }
        assertEquals(listOf("Function0", "Function1", "Function1", "Function1"), own)
    }
}
