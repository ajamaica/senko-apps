package com.usesenko.app.ui.chat

import android.content.Context
import androidx.compose.material3.Text
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.R
import com.usesenko.app.data.repository.MCPRepository
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.util.UUID

class ChatServiceSheetUiTest {
    @get:Rule val compose = createComposeRule()
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val repository = MCPRepository(context)
    private val session = "service-ui-${UUID.randomUUID()}"
    private val owned = mutableListOf<String>()

    @After fun cleanup() {
        repository.clearSessionOverrides(session)
        owned.forEach(repository::delete)
    }

    @Test fun sheetShowsContentAndBothHeaderActions() {
        var closed = 0
        var leading = 0
        compose.setContent {
            SenkoTheme {
                StandardChatSheet("Fixture title", { closed++ }, leadingAction = {
                    androidx.compose.material3.TextButton(onClick = { leading++ }) { Text("Fixture action") }
                }) { Text("Fixture content") }
            }
        }
        compose.onNodeWithText("Fixture title").assertIsDisplayed()
        compose.onNodeWithText("Fixture content").assertIsDisplayed()
        compose.onNodeWithText("Fixture action").performClick()
        compose.onNodeWithContentDescription(context.getString(R.string.standard_sheet_close)).performClick()
        compose.runOnIdle { assertEquals(1, leading); assertEquals(1, closed) }
    }

    @Test fun headerCanBeOmittedWithoutHidingContent() {
        compose.setContent { SenkoTheme { StandardChatSheet("Hidden title", {}, showHeader = false) { Text("Visible content") } } }
        compose.onNodeWithText("Hidden title").assertDoesNotExist()
        compose.onNodeWithText("Visible content").assertIsDisplayed()
    }

    @Test fun integrationSwitchPersistsOnlyTheSelectedChat() {
        // This case needs a fresh test-emulator library to identify its one switch.
        assertTrue("Use a test emulator with no existing MCP entries", repository.servers.value.isEmpty())
        val id = "fixture-${UUID.randomUUID()}"
        owned += id
        val longNote = "Inert fixture ".repeat(100)
        assertTrue(repository.add(MCPRepository.MCPServerConfig(id = id, note = longNote, url = "https://example.invalid/mcp")))
        owned += "senko-web"
        // Only the exact managed configuration is the managed service (and hidden); another under its id is not.
        assertTrue(repository.add(MCPRepository.MCPServerConfig(id = "senko-web", command = MCPRepository.MANAGED_COMMAND,
            args = listOf(MCPRepository.MANAGED_SCRIPT))))
        compose.setContent { SenkoTheme { SessionMcpsSheet(session, repository, {}) } }
        compose.onNodeWithText(id).assertIsDisplayed()
        compose.onNodeWithText(longNote.trim().take(200) + "…").assertIsDisplayed()
        compose.onNodeWithText("senko-web").assertDoesNotExist()
        compose.onAllNodes(isToggleable()).assertCountEquals(1)
        compose.onNode(isToggleable()).assertIsOn().performClick()
        compose.runOnIdle {
            assertFalse(repository.isEnabledForSession(id, session))
            assertTrue(repository.isEnabledForSession(id, "$session-other"))
            assertTrue(repository.servers.value.first { it.id == id }.enabled)
            assertFalse(MCPRepository(context).isEnabledForSession(id, session))
        }
        var transport = ""
        compose.runOnIdle {
            val withoutNote = repository.servers.value.first { it.id == id }.copy(note = null)
            transport = withoutNote.transportSummary
            assertTrue(repository.update(withoutNote))
        }
        compose.onNodeWithText(transport).assertIsDisplayed()
        compose.onNode(isToggleable()).assertIsOff()
    }

    @Test fun aServiceWithoutANoteShowsItsAddressOrCommandWithoutSecrets() {
        val remote = "fixture-${UUID.randomUUID()}"
        val local = "fixture-${UUID.randomUUID()}"
        owned += listOf(remote, local)
        assertTrue(repository.add(MCPRepository.MCPServerConfig(id = remote,
            url = "https://fixture-user:fixture-pass@example.invalid/mcp?api_key=fixture-key-000")))
        assertTrue(repository.add(MCPRepository.MCPServerConfig(id = local, command = "fixture-command",
            args = listOf("--api-key", "fixture-arg-000", "--port", "80"))))
        compose.setContent { SenkoTheme { SessionMcpsSheet(session, repository, {}) } }
        compose.onNodeWithText("https://\u2022\u2022\u2022@example.invalid/mcp?api_key=\u2022\u2022\u2022").assertIsDisplayed()
        compose.onNodeWithText("fixture-command --api-key \u2022\u2022\u2022 --port 80").assertIsDisplayed()
        for (hidden in listOf("fixture-pass", "fixture-key-000", "fixture-arg-000")) {
            compose.onAllNodes(androidx.compose.ui.test.hasText(hidden, substring = true)).assertCountEquals(0)
        }
    }
}
