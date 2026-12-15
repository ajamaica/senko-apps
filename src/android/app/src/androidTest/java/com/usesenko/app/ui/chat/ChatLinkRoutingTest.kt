package com.usesenko.app.ui.chat

import android.content.ContextWrapper
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.sandbox.SandboxKernel
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

@RunWith(AndroidJUnit4::class)
class ChatLinkRoutingTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val session = "link-check-${UUID.randomUUID()}"
    private val otherSession = "link-check-${UUID.randomUUID()}"
    private val root = File(context.filesDir, "senko-sessions/$session/workspace")
    private val otherRoot = File(context.filesDir, "senko-sessions/$otherSession/workspace")
    private val shared = File(context.cacheDir, session)
    private val mount = "/var/senko/link-check"
    private var oldSharedMount: String? = null
    private var oldWorkspaceMount: String? = null

    @Before fun prepare() {
        root.mkdirs(); otherRoot.mkdirs(); shared.mkdirs()
        File(root, "plain.txt").writeText("owner")
        File(otherRoot, "plain.txt").writeText("other")
        File(otherRoot, "other-only.txt").writeText("other only")
        File(root, "日本 + #.html").writeText("inert")
        File(root, "subdir").mkdirs()
        File(shared, "shared.txt").writeText("shared")
        oldSharedMount = SandboxKernel.bindMounts.put(mount, shared.path)
        // Deliberately point the legacy global mount at a different conversation.
        oldWorkspaceMount = SandboxKernel.bindMounts.put("/var/senko/workspace", otherRoot.path)
    }

    @After fun cleanup() {
        fun restore(key: String, previous: String?) {
            if (previous == null) SandboxKernel.bindMounts.remove(key) else SandboxKernel.bindMounts[key] = previous
        }
        restore(mount, oldSharedMount)
        restore("/var/senko/workspace", oldWorkspaceMount)
        root.parentFile?.deleteRecursively(); otherRoot.parentFile?.deleteRecursively(); shared.deleteRecursively()
    }

    private fun resolve(url: String) = ChatLinkResolver.resolve(url, session, context)
    private fun assertFile(expected: File, url: String) {
        val action = resolve(url)
        assertTrue("$url produced $action", action is ChatLinkAction.SandboxFile)
        val item = (action as ChatLinkAction.SandboxFile).item
        assertEquals(expected.canonicalFile, item.file.canonicalFile)
        assertEquals(expected.name, item.name)
        assertEquals(expected.length(), item.size)
        assertEquals(expected.lastModified(), item.modifiedMs)
        assertFalse(item.isDirectory)
        assertFalse(item.isSymlink)
        assertNull(item.guestPath)
    }

    @Test fun browserAndExternalSchemesKeepTheirTrimmedURL() {
        listOf("https://example.test/a", "HTTP://example.test", "example.test", "workspace/plain.txt", "about:blank",
            "file:///var/senko/workspace/plain.txt", "file://example.test/x").forEach {
            assertEquals(ChatLinkAction.Web(it), resolve("  $it  "))
        }
        assertEquals(ChatLinkAction.Web("    "), resolve("    "))
        assertEquals(ChatLinkAction.Web(""), resolve(""))
        listOf("mailto:test@example.test", "tel:123", "custom:thing", "data:text/plain,inert",
            "blob:https://example.test/a", "senko://new", "senko://unknown/path", "SENKO://workspace/plain.txt",
            "senko:/workspace/plain.txt", "senko://var/senko/workspace/plain.txt").forEach {
            assertEquals(ChatLinkAction.ExternalApp(it), resolve("  $it  "))
        }
        assertEquals(ChatLinkAction.DeepLink(DeepLinkAction.OpenSettingsScreen("settings")), resolve("senko://settings"))
    }

    @Test fun sessionFilesUseTheOwningChatAndNeverTheGlobalWorkspace() {
        listOf("senko://workspace/plain.txt", "senko:///var/senko/workspace/plain.txt", "/var/senko/workspace/plain.txt",
            "senko://workspace/plain.txt?x=1").forEach { assertFile(File(root, "plain.txt"), it) }
        val missing = "senko://workspace/other-only.txt"
        assertEquals(ChatLinkAction.ExternalApp(missing), resolve(missing))
        val own = "senko://workspace/plain.txt"
        assertEquals(ChatLinkAction.ExternalApp(own), ChatLinkResolver.resolve(own, null, context))
        assertEquals(ChatLinkAction.ExternalApp(own), ChatLinkResolver.resolve(own, session, null))
    }

    @Test fun sharedMountsRemainAvailableWithoutAChat() {
        assertFile(File(shared, "shared.txt"), "senko://link-check/shared.txt")
        assertFile(File(shared, "shared.txt"), "$mount/shared.txt")
        val value = ChatLinkResolver.resolve("senko://link-check/shared.txt", null, context)
        assertTrue(value is ChatLinkAction.SandboxFile)
        assertEquals(File(shared, "shared.txt").canonicalFile, (value as ChatLinkAction.SandboxFile).item.file.canonicalFile)
    }

    @Test fun unicodeAndLiteralPlusHashAndPercentFilenamesResolveInOrder() {
        val encoded = Uri.encode("日本 + #.html")
        listOf("日本 + #.html", encoded, Uri.encode(encoded)).forEach { assertFile(File(root, "日本 + #.html"), "senko://workspace/$it") }
        val literal = File(root, "%E6%97%A5.txt").apply { writeText("literal percent") }
        val decoded = File(root, "日.txt").apply { writeText("decoded") }
        val url = "senko://workspace/%25E6%2597%25A5.txt"
        assertFile(literal, url)
        assertTrue(literal.delete())
        assertFile(decoded, url)
    }

    @Test fun encodedAbsoluteGuestAddressesAreDecodedBeforeRootSelection() {
        val path = "/var/senko/workspace/plain.txt"
        listOf(Uri.encode(path), Uri.encode(Uri.encode(path))).forEach {
            assertFile(File(root, "plain.txt"), "senko://$it")
        }
    }

    @Test fun existingDirectoryWinsOverTheSecondDecodedFile() {
        File(root, "collision%20name.txt").mkdirs()
        File(root, "collision name.txt").writeText("must not open")
        val url = "senko://workspace/collision%2520name.txt"
        assertEquals(ChatLinkAction.ExternalApp(url), resolve(url))
    }

    @Test fun hostFileLinksResolveSavedLegacyPathsAndSymlinkMetadata() {
        val file = File(root, "日本 + #.html")
        val url = Uri.fromFile(file).toString()
        assertFile(file, url)
        assertFile(file, url.replace("/senko-sessions/", "/minis-sessions/"))
        val alias = File(root, "alias.html")
        android.system.Os.symlink(file.path, alias.path)
        val action = resolve(Uri.fromFile(alias).toString()) as ChatLinkAction.SandboxFile
        assertTrue(action.item.isSymlink)
        assertEquals("alias.html", action.item.name)
        assertEquals(file.canonicalFile, action.item.file.canonicalFile)
    }

    @Test fun missingFilesAndDirectoriesUseTheExistingFallback() {
        listOf("senko://workspace/missing.txt", "senko://workspace/", "senko://workspace", "senko://workspace/subdir").forEach {
            assertEquals(ChatLinkAction.ExternalApp(it), resolve(it))
        }
        assertEquals(ChatLinkAction.Web("/var/senko/workspace/missing.txt"), resolve("/var/senko/workspace/missing.txt"))
    }

    @Test fun bareGuestPathsTreatPercentAndQuestionMarksAsFilenameCharacters() {
        val percent = File(root, "a%20b.txt").apply { writeText("percent") }
        val space = File(root, "a b.txt").apply { writeText("space") }
        val question = File(root, "a?b.txt").apply { writeText("question") }
        assertFile(percent, "/var/senko/workspace/a%20b.txt")
        assertFile(space, "senko://workspace/a%20b.txt")
        assertFile(question, "/var/senko/workspace/a?b.txt")
        val encoded = "/var/senko/workspace/a%3Fb.txt"
        assertEquals(ChatLinkAction.Web(encoded), resolve(encoded))
    }

    @Test fun sessionHtmlLinksStayWithinTheirOwningChatAndEscapeSegments() {
        assertEquals("senko://workspace/${Uri.encode("日本 + #.html")}",
            ChatLinkResolver.sessionHtmlUrl(File(root, "日本 + #.html"), session, context))
        assertEquals("senko://workspace/subdir/page.html",
            ChatLinkResolver.sessionHtmlUrl(File(root, "subdir/page.html"), session, context))
        assertNull(ChatLinkResolver.sessionHtmlUrl(File(otherRoot, "plain.txt"), session, context))
        assertNull(ChatLinkResolver.sessionHtmlUrl(File(root, "../../$otherSession/workspace/plain.txt"), session, context))
        assertNull(ChatLinkResolver.sessionHtmlUrl(File(root, "plain.txt"), null, context))
        listOf("other/page.html", "plain.html", "").forEach {
            assertNull(ChatLinkResolver.sessionHtmlUrl(File(root.parentFile, it), session, context))
        }
        assertEquals("senko://workspace", ChatLinkResolver.sessionHtmlUrl(root, session, context))
        // Every supported per-session scope keeps its relative address.
        listOf("attachments", "offloads", "browser", "workspace").forEach {
            assertEquals("senko://$it/page.html", ChatLinkResolver.sessionHtmlUrl(File(root.parentFile, "$it/page.html"), session, context))
        }
    }

    @Test fun deepLinkDispatchIsRestrictedToTheSenkoPackage() {
        var captured: Intent? = null
        val receiver = object : ContextWrapper(context) {
            override fun startActivity(intent: Intent) { captured = intent }
        }
        ChatLinkResolver.dispatchDeepLink(receiver, "  senko://settings  ")
        val intent = requireNotNull(captured)
        assertEquals(Intent.ACTION_VIEW, intent.action)
        assertEquals("senko://settings", intent.dataString)
        assertEquals(context.packageName, intent.`package`)
        assertNull(intent.component)
        assertEquals(Intent.FLAG_ACTIVITY_NEW_TASK, intent.flags)
    }

    @Test fun unavailableActivityCannotCrashTheChat() {
        listOf(ActivityNotFoundException("inert fixture"), SecurityException("inert fixture")).forEach { failure ->
            val receiver = object : ContextWrapper(context) {
                override fun startActivity(intent: Intent) { throw failure }
            }
            ChatLinkResolver.dispatchDeepLink(receiver, "  senko://settings  ")
        }
    }
}
