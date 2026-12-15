package com.usesenko.app.system

import com.usesenko.app.data.db.SessionTitle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AppShortcutsTest {
    private val chats = (1..4).map { SessionTitle("s$it", " Chat $it ") }
    private val tasks = (1..3).map { "t$it" to "Task $it" }

    @Test fun chatsComeFirstAndEachKindIsLimited() {
        val ids = AppShortcuts.plan(chats, tasks, capacity = 12).map { it.id }
        assertEquals(listOf("chat_s1", "chat_s2", "chat_s3", "task_t1", "task_t2"), ids)
    }

    @Test fun ranksFollowOrderAndLabelsAreTrimmed() {
        val plan = AppShortcuts.plan(chats, tasks, capacity = 12)
        assertEquals(plan.indices.toList(), plan.map { it.rank })
        assertEquals("Chat 1", plan.first().label)
    }

    @Test fun capacityDropsTasksBeforeChats() {
        assertEquals(listOf("chat_s1", "chat_s2"), AppShortcuts.plan(chats, tasks, capacity = 2).map { it.id })
        assertTrue(AppShortcuts.plan(chats, tasks, capacity = -1).isEmpty())
    }
}
