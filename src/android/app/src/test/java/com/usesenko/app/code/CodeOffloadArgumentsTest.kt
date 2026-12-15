package com.usesenko.app.code

import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.sandbox.offload.CodeOffloadHandler
import com.usesenko.app.sandbox.offload.CodeOffloadHandler.Arguments
import com.usesenko.app.ui.chat.blocks.code.CodeProjectCard
import com.usesenko.app.ui.chat.blocks.code.CodeProjectRenderer
import java.io.File
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** `senko-code`'s help, arguments, project lookup and card on the JVM (Phase 3 Task 10; iOS twin CodeOffloadToolTests). */
class CodeOffloadArgumentsTest {
    /** iOS's `CodeAgentTool.help`, read from its source: the Swift multi-line literal with its indentation taken off. */
    private fun iosHelp(): String {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            val file = File(dir, "src/ios/Code/Senko/MainChat/CodeOffloadBridge.swift")
            if (file.isFile) {
                val source = file.readText()
                val start = source.indexOf("static let help = \"\"\"\n").also { check(it >= 0) } + "static let help = \"\"\"\n".length
                val end = source.indexOf("\"\"\"", start)
                return source.substring(start, end).trimEnd(' ').removeSuffix("\n").trimIndent()
            }
            dir = dir.parentFile
        }
        throw AssertionError("the iOS bridge isn't above ${File("").absolutePath}")
    }

    @Test fun helpMatchesIosHelpExceptFormatting() {
        assertEquals(iosHelp(), CodeOffloadHandler.HELP)
        assertEquals("senko-code", CodeOffloadHandler.TOOL)
        for (args in listOf(emptyList(), listOf("--help"), listOf("help"), listOf("ask", "--help"), listOf("list", "--help"))) {
            assertEquals("$args", Arguments.Help, Arguments.parse(args))
        }
    }

    /** A task that is literally `--help` (or starts with a dash) is a task, not a help request. */
    @Test fun taskIsAnyText() {
        assertEquals(Arguments.Call("ask", "senko", "--help"), Arguments.parse(listOf("ask", "senko", "--task", "--help")))
        assertEquals(Arguments.Call("ask", "senko", "-x fix it"), Arguments.parse(listOf("ask", "senko", "--task", "-x fix it")))
        assertEquals(Arguments.Call("open", "senko"), Arguments.parse(listOf("open", "senko")))
        assertEquals(Arguments.Call("list"), Arguments.parse(listOf("list")))
    }

    @Test fun unknownFlagIsRefused() {
        for (args in listOf(
            listOf("ask", "p", "--task", "x", "--env", "A=B"),
            listOf("ask", "p", "--env", "A=B"),
            listOf("ask", "p", "--task", "x", "--task", "y"),
            listOf("ask", "p", "--file", "/root/x"),
            listOf("open", "p", "--task", "x"),
            listOf("open"),
            listOf("open", "a", "b"),
            listOf("ask", "--task", "x"),
            listOf("list", "extra"),
            listOf("list", "--all", "x"),
            listOf("run", "p"),
        )) {
            val parsed = Arguments.parse(args)
            assertTrue("$args: $parsed", parsed is Arguments.Invalid)
        }
    }

    @Test fun taskTooLongIsInvalid() {
        assertEquals(8_000, CodeOffloadHandler.MAX_TASK_CHARACTERS)
        val most = "a".repeat(8_000)
        assertEquals(Arguments.Call("ask", "p", most), Arguments.parse(listOf("ask", "p", "--task", most)))
        for (task in listOf("a".repeat(8_001), "", "   \n")) {
            assertTrue(Arguments.parse(listOf("ask", "p", "--task", task)) is Arguments.Invalid)
        }
        assertTrue(Arguments.parse(listOf("ask", "p", "--task")) is Arguments.Invalid)
        assertTrue(Arguments.parse(listOf("ask", "p")) is Arguments.Invalid)
    }

    private fun recent(title: String, lastOpened: Long, location: CodeProjectLocation = CodeProjectLocation.Library(title)) =
        CodeRecent(CodeProjectId(UUID.randomUUID().toString()), title, location, lastOpened, isGit = false)

    @Test fun projectsAreFoundByName() {
        val old = recent("senko", 1)
        val new = recent("senko", 5)
        val other = recent("Other", 3)
        val all = listOf(old, new, other)
        assertEquals("the newest of a name", new, CodeOffloadHandler.find("senko", all))
        assertEquals(other, CodeOffloadHandler.find("other", all))
        assertNull("two loose matches", CodeOffloadHandler.find("SENKO", listOf(recent("senko", 1), recent("Senko", 2))))
        assertNull(CodeOffloadHandler.find("nope", all))
        assertEquals("/var/senko/shared/Code/senko", CodeOffloadHandler.guestPath(new))
        assertNull(CodeOffloadHandler.guestPath(recent("Away", 1, CodeProjectLocation.Folder("/storage/x"))))
        assertEquals(new.id.raw, CodeOffloadHandler.documentRef(new).id)
        assertEquals("code", CodeOffloadHandler.documentRef(new).kind)
        assertTrue("no Linux in what the tool says", !CodeOffloadHandler.OUTSIDE_PATH.contains("Linux"))
    }

    @Test fun cardParseRejectsBadInput() {
        val id = UUID.randomUUID().toString()
        assertNotNull(CodeProjectCard.parse("""{"id":"$id","name":"senko","task":"fix it"}"""))
        assertEquals(CodeProjectCard(id, "senko", null), CodeProjectCard.parse("""{"id":"$id","name":"senko"}"""))
        val exact = """{"id":"$id","name":"senko","task":"x"}"""
        val padded = exact + " ".repeat(4097 - exact.toByteArray().size)
        assertEquals(4097, padded.toByteArray().size)
        assertNull("4,097 bytes", CodeProjectCard.parse(padded))
        assertNotNull(CodeProjectCard.parse(exact + " ".repeat(4096 - exact.toByteArray().size)))
        assertNull("not a project id", CodeProjectCard.parse("""{"id":"not-a-project","name":"senko"}"""))
        assertNull(CodeProjectCard.parse("""{"id":"","name":"senko"}"""))
        assertNull(CodeProjectCard.parse("""{"id":"$id","name":""}"""))
        assertNull(CodeProjectCard.parse("""{"id":"$id","name":"${"n".repeat(121)}"}"""))
        assertNull(CodeProjectCard.parse("""{"name":"senko"}"""))
        assertNull(CodeProjectCard.parse("not json"))
        assertEquals("code-project", CodeProjectRenderer.language)
        assertEquals(4096, CodeProjectRenderer.maxBytes)
        // A long task is cut in the card, which stays under the renderer's limit and parses.
        val fence = CodeProjectCard.fence(id, "senko", "é".repeat(8_000))
        assertTrue(fence.startsWith("```code-project\n") && fence.endsWith("\n```"))
        val body = fence.removePrefix("```code-project\n").removeSuffix("\n```")
        assertTrue(body.toByteArray().size <= 4096)
        assertEquals("é".repeat(600) + "…", CodeProjectCard.parse(body)?.task)
        // Cut by code points: an emoji at the cut stays whole, and an emoji name of 120 parses.
        val emoji = CodeProjectCard.fence(id, "😀".repeat(130), "😀".repeat(700)).removePrefix("```code-project\n").removeSuffix("\n```")
        val parsed = CodeProjectCard.parse(emoji)!!
        assertEquals("😀".repeat(120), parsed.name)
        assertEquals("😀".repeat(600) + "…", parsed.task)
        assertEquals(CodeProjectCard(id, "a/b", "fix it"), CodeProjectCard.parse(CodeProjectCard.fence(id, "a/b", "fix it").removePrefix("```code-project\n").removeSuffix("\n```")))
    }
}
