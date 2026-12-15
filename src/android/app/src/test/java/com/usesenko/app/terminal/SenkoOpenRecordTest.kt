package com.usesenko.app.terminal

import com.usesenko.app.terminal.SenkoOpenRecord.Refusal
import com.usesenko.app.terminal.SenkoOpenRecord.Verdict
import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What the host does with a `senko-open` record a guest process printed
 * (`docs/cleanroom/shared/senko-open.md`): the record's text is the guest's, so only web pages
 * and the chat's own files are opened, and a file only when no symbolic link is on the way to it.
 * Made-up paths in a temporary folder.
 */
class SenkoOpenRecordTest {
    private fun refusal(payload: String) = (SenkoOpenRecord.check(payload) as? Verdict.Refused)?.why

    @Test fun webPagesAndChatFilesAreAccepted() {
        for (url in listOf("https://example.com/a?b=c#d", "HTTP://example.com", "http://127.0.0.1:8080/", "about:blank")) {
            assertEquals(url, Verdict.Web(url), SenkoOpenRecord.check(url))
        }
        for (path in listOf("workspace/report.md", "attachments/chart.png", "offloads/a/b.txt", "browser/page.html",
            "skills/made-up/SKILL.md", "memory/notes.md", "shared/x.pdf", "mounts/Made%20Up/a.docx", "workspace/a%20b.txt?x=1")) {
            val verdict = SenkoOpenRecord.check("senko://$path")
            assertTrue("$path: $verdict", verdict is Verdict.Resource)
        }
        assertEquals(Verdict.Resource("senko://workspace/a", "workspace/a"), SenkoOpenRecord.check("SENKO://workspace/a"))
    }

    @Test fun controlCharactersAreRefused() {
        for (control in listOf('\u0000', '\u0007', '\n', '\r', '\t', '\u001b', '\u007f', '\u0080', '\u0085', '\u009b', '\u009f')) {
            assertEquals("U+%04X".format(control.code), Refusal.CONTROL, refusal("https://example.com/a${control}b"))
            assertEquals(Refusal.CONTROL, refusal("senko://workspace/a${control}b"))
        }
        // Beyond C1 is ordinary text.
        assertTrue(SenkoOpenRecord.check("senko://workspace/é漢.md") is Verdict.Resource)
    }

    /** What `trim()` would remove, or any other white space, would make the stored address differ from the one opened. */
    @Test fun whiteSpaceOtherThanAnInteriorSpaceInAFileRecordIsRefused() {
        for (url in listOf("https://x.example ", "https://x.example\u00a0", " https://x.example", "https://x.example/a b",
            "http://x.example/a b", "about:a b", "senko://workspace/a\u2003b", "senko://workspace/a\u00a0b.html",
            "senko://workspace/a.html ", " senko://workspace/a.html", "https://x.example\u3000", "https://x.example\u2028",
            "senko://workspace/a\u2029b", "https://x.example\u202f", "https://x.example\u1680")) {
            assertEquals(url, Refusal.WHITESPACE, refusal(url))
        }
        for (url in listOf("senko://workspace/a\tb.html", "https://x.example\t")) assertTrue(url, refusal(url) != null)
    }

    /** The guest script hands a path over as given: a file name with a space is a file name. */
    @Test fun aFileRecordMayHoldASpaceInside() {
        assertEquals(Verdict.Resource("senko://workspace/my file.html", "workspace/my file.html"),
            SenkoOpenRecord.check("senko://workspace/my file.html"))
        val spaced = file(File(chat, "workspace/my report/my file.html"))
        assertEquals(spaced.absoluteFile, locate((SenkoOpenRecord.check("senko://workspace/my report/my file.html") as Verdict.Resource).path))
    }

    @Test fun aRecordOver8192BytesIsRefused() {
        val fits = "https://example.com/" + "a".repeat(8192 - 20)
        assertTrue(SenkoOpenRecord.check(fits) is Verdict.Web)
        assertEquals(Refusal.TOO_LONG, refusal(fits + "a"))
        // Counted in bytes: two-byte letters fill it sooner.
        assertEquals(Refusal.TOO_LONG, refusal("senko://workspace/" + "é".repeat(4090)))
    }

    @Test fun otherSchemesAreRefused() {
        for (url in listOf("file:///data/data/x", "javascript:alert(1)", "intent://x#Intent;end", "tel:123", "mailto:a@b.c",
            "data:text/html,x", "content://x/y", "ftp://example.com", "workspace/report.md", "/var/senko/workspace/a", "", "senko:workspace/a")) {
            assertEquals(url, true, refusal(url) == Refusal.SCHEME || refusal(url) == Refusal.NOT_A_RESOURCE)
        }
    }

    @Test fun appLinksThatAreNotChatFilesAreRefused() {
        for (url in listOf("senko://settings/permissions", "senko://settings/environments?create_key=K&create_value=V",
            "senko://open_terminal?init_command=rm", "senko://views/alarm", "senko://action/voice_chat", "senko://action/new_chat",
            "senko://action/prompt?text=x", "senko://session/abc/x.html", "senko://artifacts?id=1", "senko://share",
            "senko://mcp-servers/config.json", "senko://Workspace/a", "senko://made-up/a", "senko://%77orkspace/a")) {
            assertEquals(url, Refusal.NOT_A_RESOURCE, refusal(url))
        }
    }

    @Test fun anEmptyFirstComponentIsRefused() {
        for (url in listOf("senko:///x", "senko://", "senko:///", "senko://?x=1", "senko:////var/senko/workspace/a")) {
            assertEquals(url, Refusal.EMPTY_COMPONENT, refusal(url))
        }
    }

    @Test fun dotComponentsAreRefusedPlainOrEncoded() {
        for (path in listOf("workspace/../memory/x", "workspace/./x", "workspace/a/..", "workspace/.", "mounts/../x",
            "workspace/%2e%2e/x", "workspace/%2E%2e/x", "workspace/%2e/x", "workspace/.%2e/x", "workspace/a%2f..%2fb",
            "workspace/%252e%252e/x", "workspace/%25%32%65%25%32%65/x", "workspace/a%252f..%252fb")) {
            assertEquals(path, Refusal.DOT_COMPONENT, refusal("senko://$path"))
        }
        // Dots inside a name are a name.
        for (path in listOf("workspace/..a/x", "workspace/a../x", "workspace/.hidden", "workspace/...")) {
            assertTrue(path, SenkoOpenRecord.check("senko://$path") is Verdict.Resource)
        }
    }

    @Test fun anEncodedControlCharacterIsRefused() {
        for (path in listOf("workspace/a%00b", "workspace/a%0Ab", "workspace/a%250Ab", "workspace/a%7Fb", "workspace/a%C2%85b")) {
            assertEquals(path, Refusal.CONTROL, refusal("senko://$path"))
        }
    }

    @Test fun theBrokerDropsARefusedRecord() {
        SenkoOpenUrlBroker.consume()
        for (payload in listOf("senko://settings/permissions", "senko://workspace/../x", "https://a\u0007\u001b]1337;SenkoOpenURL=senko://open_terminal")) {
            SenkoOpenUrlBroker.offer(payload)
            assertNull(payload, SenkoOpenUrlBroker.pendingUrl.value)
        }
    }

    // --- The walk to the file --------------------------------------------------------------------

    private val home: File = Files.createTempDirectory("senko-open-record").toFile()
    private val chat = File(home, "senko-sessions/made-up-chat").apply { mkdirs() }
    private val elsewhere = File(home, "app-private").apply { mkdirs() }

    @After fun clean() { home.deleteRecursively() }

    private val roots: (List<String>) -> Pair<File, Int>? = { parts ->
        when (parts.firstOrNull()) {
            "workspace" -> File(chat, "workspace").takeIf { it.isDirectory } to 1
            "mounts" -> File(home, "connected/${parts.getOrNull(1)}").takeIf { parts.size > 1 && it.isDirectory } to 2
            else -> null to 0
        }.let { (root, used) -> root?.let { it to used } }
    }

    private fun locate(path: String) = SenkoOpenRecord.locate(path, roots)

    private fun file(at: File, text: String = "made up") = at.apply { parentFile.mkdirs(); writeText(text) }

    @Test fun aPlainFileUnderTheChatsFolderIsFoundByItsRealPath() {
        val report = file(File(chat, "workspace/sub/report.md"))
        assertEquals(report.absoluteFile, locate("workspace/sub/report.md"))
        val spaced = file(File(chat, "workspace/a b.html"))
        assertEquals(spaced.absoluteFile, locate("workspace/a%20b.html"))
        val connected = file(File(home, "connected/Made Up/Taxes.xlsx"))
        assertEquals(connected.absoluteFile, locate("mounts/Made%20Up/Taxes.xlsx"))
    }

    @Test fun aLinkAnywhereOnTheWayIsNotFollowed() {
        val secret = file(File(elsewhere, "secret.txt"))
        File(chat, "workspace").mkdirs()
        Files.createSymbolicLink(File(chat, "workspace/link.txt").toPath(), secret.toPath())
        assertNull(locate("workspace/link.txt"))
        Files.createSymbolicLink(File(chat, "workspace/folder").toPath(), elsewhere.toPath())
        assertNull(locate("workspace/folder/secret.txt"))
        file(File(home, "connected/Made Up/x.txt"))
        Files.createSymbolicLink(File(home, "connected/Made Up/out").toPath(), elsewhere.toPath())
        assertNull(locate("mounts/Made%20Up/out/secret.txt"))
    }

    @Test fun aFolderAMissingFileOrAnUnknownRootOpensNothing() {
        File(chat, "workspace/dir").mkdirs()
        assertNull(locate("workspace/dir"))
        assertNull(locate("workspace/missing.txt"))
        assertNull(locate("workspace"))
        assertNull(locate("memory/x.md"))
        assertNull(locate("mounts"))
    }

    @Test fun aLiteralPercentInANameIsDecodedLikeTheAppsResolver() {
        val literal = file(File(chat, "workspace/100%.txt"))
        assertEquals(literal.absoluteFile, locate("workspace/100%25.txt"))
    }
}
