package com.usesenko.app.ui.navigation

import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.ui.sandbox.FileItem
import org.junit.Assert.*
import org.junit.Test
import java.io.File

class ChatOuterActionsTest {
    @Test fun previewPublishesTheAttachmentBeforeNavigating() {
        val previous = FilePreviewHolder.currentItem
        val item = FileItem(File("/fixture/photo.png"), "photo.png", false, false, 42)
        try {
            var opened = false
            val actions = ChatOuterActions({ route ->
                assertEquals("file_preview", route)
                assertSame(item, FilePreviewHolder.currentItem)
                opened = true
            }) { emptyList() }
            actions.preview(item)
            assertTrue(opened)
        } finally {
            FilePreviewHolder.currentItem = previous
        }
    }
    @Test fun outerDestinationsKeepSessionAndCommandEncoding() {
        val events = mutableListOf<String>()
        val actions = ChatOuterActions(events::add) { emptyList() }
        actions.settings(); actions.addProvider(); actions.selectModels(); actions.rootfs(); actions.scheduled(); actions.groups()
        actions.files(); actions.files("a / b"); actions.terminal(); actions.terminal("a / b", "echo a+b")
        assertEquals(listOf("settings", "add_provider", "onboarding_models", "rootfs_management", "scheduled_tasks", "model_groups",
            "chat_files", "chat_files?sessionId=a%20%2F%20b", "terminal", "terminal?initCommand=echo%20a%2Bb&sessionId=a%20%2F%20b"), events)
    }
    @Test fun openAiConnectionUsesTheLatestFirstMatchingOauthInstance() {
        var providers = emptyList<ProviderInstance>()
        val events = mutableListOf<String>()
        val actions = ChatOuterActions(events::add) { providers }
        actions.connectOpenAI()
        providers = listOf(ProviderInstance("key", "Key", ProviderType.openAI, ProviderCredential.apiKey),
            ProviderInstance("oauth", "OAuth", ProviderType.openAI, ProviderCredential.oauth))
        actions.connectOpenAI()
        assertEquals(listOf("connect_openai", "provider/oauth"), events)
    }
}
