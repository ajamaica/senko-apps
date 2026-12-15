package com.usesenko.app.ui.chat

import android.content.Context
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextReplacement
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.R
import com.usesenko.app.ui.settings.SkillRowItem
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.util.UUID

class ChatSkillSelectionUiTest {
    @get:Rule val compose = createComposeRule()
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val repository = SkillRepository(context)
    private val session = "chat-skill-ui-${UUID.randomUUID()}"
    private val owned = mutableListOf<String>()
    private fun fixture(suffix: String): SkillRepository.Skill {
        val name = "chat-skill-${UUID.randomUUID()}-$suffix"
        return checkNotNull(repository.importFromContent("---\nname: $name\ndescription: Inert UI fixture\n---\nNo commands.")).also { owned += it.id }
    }
    @After fun cleanUp() {
        repository.clearSessionOverrides(session)
        owned.forEach(repository::delete)
    }
    @Test fun filteredBulkAndIndividualSwitchPersistOnlyThisChatsOverrides() {
        val first = fixture("first")
        val second = fixture("second")
        compose.setContent { SenkoTheme { SessionSkillsSheet(session, repository, {}) } }
        compose.onNode(hasSetTextAction() and hasAnyAncestor(hasTestTag("chat.skills.search"))).performTextReplacement(first.name)
        compose.onNodeWithContentDescription(first.name).assertIsOn()
        compose.onNodeWithTag("chat.skills.bulk").performClick()
        compose.runOnIdle {
            assertFalse(repository.isEnabledForSession(first.id, session))
            assertTrue(repository.isEnabledForSession(second.id, session))
            assertTrue(repository.skills.value.first { it.id == first.id }.isEnabled)
            assertTrue(repository.isEnabledForSession(first.id, "$session-other"))
        }
        compose.onNode(hasText(first.name) and !hasSetTextAction()).performClick()
        compose.runOnIdle { assertTrue(repository.isEnabledForSession(first.id, session)) }
        compose.onNodeWithContentDescription(first.name).performClick()
        val unmatched = "unmatched-${UUID.randomUUID()}"
        compose.onNode(hasSetTextAction() and hasAnyAncestor(hasTestTag("chat.skills.search"))).performTextReplacement(unmatched)
        compose.onNodeWithText(context.getString(R.string.skills_search_no_match, unmatched)).assertIsDisplayed()
        compose.onNode(hasSetTextAction() and hasAnyAncestor(hasTestTag("chat.skills.search"))).performTextReplacement(second.name)
        compose.onNodeWithContentDescription(second.name).performClick()
        compose.runOnIdle {
            val reloaded = SkillRepository(context)
            assertFalse(reloaded.isEnabledForSession(first.id, session))
            assertFalse(reloaded.isEnabledForSession(second.id, session))
            assertTrue(reloaded.skills.value.first { it.id == first.id }.isEnabled)
        }
    }

    @Test fun navigationRowAndSwitchHaveIndependentActions() {
        var opens = 0
        var value = true
        compose.setContent {
            SenkoTheme {
                SkillRowItem("Navigable skill", "Details", SkillRepository.ImportSource.FILE,
                    isEnabled = true, onToggle = { value = it }, onClick = { opens++ })
            }
        }
        compose.onNodeWithText("Navigable skill").performClick()
        compose.runOnIdle { assertEquals(1, opens); assertTrue(value) }
        compose.onNodeWithContentDescription("Navigable skill").performClick()
        compose.runOnIdle { assertEquals(1, opens); assertFalse(value) }
    }
}
