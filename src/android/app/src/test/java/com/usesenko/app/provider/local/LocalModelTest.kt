package com.usesenko.app.provider.local

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.data.model.LLMMessage
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class LocalModelPromptTest {
    @Test
    fun `card commands gain the block flag`() {
        assertEquals("android-weather report --block", LocalModelPrompt.addingCardFlag("android-weather"))
        assertEquals("android-weather report --block", LocalModelPrompt.addingCardFlag(" android-weather current "))
        assertEquals("android-calendar list --days 2 --block", LocalModelPrompt.addingCardFlag("android-calendar list --days 2"))
        assertEquals("android-sensors snapshot --block", LocalModelPrompt.addingCardFlag("android-sensors snapshot"))
    }

    @Test
    fun `other commands stay as written`() {
        for (command in listOf(
            "android-weather report --block", "android-calendar list --help", "android-weather report | head",
            "android-calendar list; ls", "android-calendar create --title x", "ls -la",
        )) assertEquals(command, LocalModelPrompt.addingCardFlag(command))
    }

    @Test
    fun `cards decode block fields`() {
        val card = "```weather\n{\"t\":1}\n```"
        val output = JSONObject().put("weather_block", card).put("other", "x").toString()
        assertEquals(listOf(card), LocalModelPrompt.cards(output))
        assertTrue(LocalModelPrompt.cards("""{"map_block":"plain"}""").isEmpty())
    }

    @Test
    fun `missing cards come from this turn only`() {
        val old = "```weather\nold\n```"
        val new = "```agenda\nnew\n```"
        val messages = listOf(
            user("earlier"),
            user("", AgentContentPart.ToolResult("1", "shell_execute", JSONObject().put("weather_block", old).toString())),
            user("what's on today?"),
            LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = listOf(AgentContentPart.ToolUse("2", "shell_execute", JSONObject()))),
            user("", AgentContentPart.ToolResult("2", "shell_execute", JSONObject().put("agenda_block", new).toString())),
        )
        assertEquals(listOf(new), LocalModelPrompt.missingCards(messages, "You have one event."))
        assertTrue(LocalModelPrompt.missingCards(messages, "Here:\n$new").isEmpty())
    }

    @Test
    fun `compact tools keep five short tools`() {
        val param = AgentToolParam("string", "The command. More detail here.")
        val tools = listOf("shell_execute", "browser_use", "memory_get").map {
            AgentToolDefinition(it, "long description", mapOf("command" to param))
        }
        val compact = LocalModelPrompt.compactTools(tools)
        assertEquals(listOf("shell_execute", "memory_get"), compact.map { it.name })
        assertEquals("The command", compact.first().parameters.getValue("command").description)
    }

    @Test
    fun `agent turns use the compact prompt`() {
        val tools = listOf(AgentToolDefinition("shell_execute", "", emptyMap()))
        val none = emptyList<AgentToolDefinition>()
        // The compact prompt offers senko-code only when the chat's own prompt does (Code on, not a Code conversation).
        assertEquals(LocalModelPrompt.instructionsFor(code = false), LocalModelPrompt.systemInstruction("full prompt", tools, tools))
        val withCode = "full prompt\n" + com.usesenko.app.ui.chat.engine.context.SystemPromptText.codePromptLine(true)
        assertEquals(LocalModelPrompt.instructionsFor(code = com.usesenko.app.code.core.CodeFeature.isEnabled),
            LocalModelPrompt.systemInstruction(withCode, tools, tools))
        // A model without tools on an agent turn chats honestly instead.
        assertEquals(LocalModelPrompt.chatInstructions, LocalModelPrompt.systemInstruction("full prompt", tools, none))
        assertEquals("Summarize.", LocalModelPrompt.systemInstruction("Summarize.", none, none))
        assertEquals(LocalModelPrompt.chatInstructions, LocalModelPrompt.systemInstruction("x".repeat(5_000), none, none))
        assertEquals(LocalModelPrompt.chatInstructions, LocalModelPrompt.systemInstruction(null, none, none))
    }
}

class LocalModelHistoryTest {
    @Test
    fun `tool calls and results map to model and tool turns`() {
        val turns = LocalModelProvider.turns(listOf(
            user("weather?"),
            LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = listOf(
                AgentContentPart.Text("Checking."),
                AgentContentPart.ToolUse("1", "shell_execute", JSONObject().put("command", "android-weather")),
            )),
            user("", AgentContentPart.ToolResult("1", "shell_execute", "sunny")),
        ))
        assertEquals(3, turns.size)
        assertEquals("weather?", turns[0].text)
        assertTrue(turns[1].isModel())
        assertEquals("Checking.", turns[1].text)
        assertEquals("shell_execute" to """{"command":"android-weather"}""", turns[1].pairs.single())
        assertEquals("shell_execute" to "sunny", turns[2].pairs.single())
        assertFalse(turns[2].isModel())
    }

    @Test
    fun `a trailing model turn gets a user turn to answer`() {
        val turns = LocalModelProvider.turns(listOf(user("hi"), LLMMessage(LLMMessage.Role.ASSISTANT, "Hello")))
        assertEquals("Continue.", turns.last().text)
        assertFalse(turns.last().isModel())
    }

    @Test
    fun `plain messages without parts use their content`() {
        assertEquals("hi", LocalModelProvider.turns(listOf(LLMMessage(LLMMessage.Role.USER, "hi"))).single().text)
    }
}

class LocalModelCatalogTest {
    @Test
    fun `specs are unique, hashed and resolvable`() {
        val specs = LocalModelCatalog.all
        assertEquals(specs.size, specs.map { it.id }.toSet().size)
        for (spec in specs) {
            assertTrue(spec.sha256.matches(Regex("[0-9a-f]{64}")))
            assertTrue(spec.file.endsWith(".litertlm"))
            assertSame(spec, LocalModelCatalog.spec(spec.id))
            assertEquals(spec.id, spec.llmModel("x").id)
        }
        assertEquals(null, LocalModelCatalog.spec("gpt-5"))
    }
}

private fun user(text: String, vararg parts: AgentContentPart) =
    LLMMessage(LLMMessage.Role.USER, text, contentParts = if (parts.isEmpty() && text.isNotEmpty()) listOf(AgentContentPart.Text(text)) else parts.toList())
