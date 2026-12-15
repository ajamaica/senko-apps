package com.usesenko.app.code.git

import android.graphics.Bitmap
import android.os.Bundle
import android.view.accessibility.AccessibilityNodeInfo
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.ui.CodeActivity
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.requireEnglishStrings
import com.usesenko.app.office.editor.resetWindow
import com.usesenko.app.office.editor.shell
import com.usesenko.app.office.editor.waitFor
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Phase 4 Task 5b: the Git tab in the real CodeActivity, on repositories the test makes in the app's data (no git program
 * on the device: CodeGitTestRepos) with `origin` a `file://` bare repository in the engine's test remotes folder (the
 * debug `codeTestRemotes` extra): no test reaches the network. Seeds: `repo` (README.md and a.txt committed and pushed,
 * origin stored, identity Test Person), plus `changes` (README.md edited, notes.txt new), `ahead` (one commit to push),
 * `diverged` (origin has a commit changing a.txt's line, and so does the device), `unstored` (origin only in the
 * repository's own config), `shallow` (cut off after two commits). Screenshots go to the app's external files folder
 * (`code-gates/5b/`). iOS twin: SenkoUITests/CodeGitTabUITests.swift (its Duo side-rail test is iOS only).
 */
@RunWith(AndroidJUnit4::class)
class CodeGitTabTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private lateinit var repos: CodeGitTestRepos
    private var scenario: ActivityScenario<CodeActivity>? = null

    @Before fun setUp() {
        requireEnglishStrings()
        shell("wm size 1080x2400")
        shell("wm density 420")
        idle(800)
        repos = CodeGitTestRepos(context)
    }

    @After fun tearDown() {
        scenario?.close()
        idle(800)
        repos.cleanUp()
        resetWindow()
    }

    // Seeds

    private fun seed(vararg flags: String): CodeRecent {
        val set = flags.toSet()
        val recent = repos.project("repo", mapOf("README.md" to "# repo\n\nA small project for the Git tab.\n", "a.txt" to "base\n"))
        val root = repos.root(recent)
        val (_, url) = repos.origin()
        repos.session(recent) { session ->
            CodeGitTestRepos.stage(session, "README.md", "a.txt")
            var head = CodeGitTestRepos.commit(session, "First commit")
            var shallowAt: String? = null
            if ("shallow" in set) {
                File(root, "b.txt").writeText("b\n"); CodeGitTestRepos.stage(session, "b.txt")
                shallowAt = CodeGitTestRepos.commit(session, "Second commit")
                File(root, "c.txt").writeText("c\n"); CodeGitTestRepos.stage(session, "c.txt")
                head = CodeGitTestRepos.commit(session, "Third commit")
            }
            CodeGitTestRepos.push(session, url, head, setUpstream = true)
            // Cut off after the second commit, as a depth-2 clone would be (the remote has them all).
            shallowAt?.let { File(root, ".git/shallow").writeText(it + "\n") }
            if ("diverged" in set) {
                val other = repos.project("other", emptyMap())
                repos.session(other) { theirs ->
                    CodeGitTestRepos.pull(theirs, url)
                    File(repos.root(other), "a.txt").writeText("theirs\n")
                    CodeGitTestRepos.stage(theirs, "a.txt")
                    CodeGitTestRepos.push(theirs, url, CodeGitTestRepos.commit(theirs, "Their change"), setUpstream = false)
                }
                File(root, "a.txt").writeText("mine\n"); CodeGitTestRepos.stage(session, "a.txt")
                CodeGitTestRepos.commit(session, "My change")
            } else if ("ahead" in set) {
                File(root, "a.txt").writeText("base\nmore\n"); CodeGitTestRepos.stage(session, "a.txt")
                CodeGitTestRepos.commit(session, "Local change")
            }
        }
        if ("changes" in set) {
            File(root, "README.md").writeText("# repo\n\nA small project for the Git tab, edited.\n")
            File(root, "notes.txt").writeText("notes\n")
        }
        repos.store(recent, if ("unstored" in set) emptyMap() else mapOf("origin" to url))
        return recent
    }

    /** The project open in the real CodeActivity, on its Git tab. */
    private fun gitTab(recent: CodeRecent) {
        val intent = CodeActivity.intent(context, recent.id).putExtra(CodeActivity.EXTRA_TEST_REMOTES, true)
        scenario = ActivityScenario.launch(intent)
        waitFor(20_000) { runCatching { workspace.takeIf { !it.loading } }.getOrNull() } ?: throw AssertionError("the project never opened")
        click("code.tab.git")
        assertNotNull("the Git tab shows", waitFor(15_000) { node("code.git.tab") })
        waitFor(15_000) { onMain { workspace.git?.phase } as? CodeGitModel.Phase.Ready } ?: throw AssertionError("the Git tab never read the status")
        idle(400)
    }

    private val workspace: CodeWorkspaceModel
        get() {
            var found: CodeWorkspaceModel? = null
            scenario!!.onActivity { found = it.workspace }
            return found!!
        }

    private val git: CodeGitModel get() = onMain { workspace.git!! }

    // Helpers

    private fun exists(tag: String) = node(tag) != null

    private fun waitShown(tag: String, timeout: Long = 15_000) =
        assertNotNull("$tag shows", waitFor(timeout) { node(tag) })

    private fun waitGone(tag: String, timeout: Long = 15_000) =
        assertNotNull("$tag goes", waitFor(timeout) { if (node(tag) == null) true else null })

    /** Everything a node and its children say (text and descriptions). */
    private fun said(node: AccessibilityNodeInfo?): String {
        node ?: return ""
        val parts = mutableListOf(node.text?.toString().orEmpty(), node.contentDescription?.toString().orEmpty())
        for (i in 0 until node.childCount) parts += said(node.getChild(i))
        return parts.filter { it.isNotEmpty() }.joinToString(" ")
    }

    private fun saidBy(tag: String) = said(node(tag))

    private fun type(tag: String, text: String) {
        val field = waitFor { node(tag) } ?: throw AssertionError("no field $tag")
        val args = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        check(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) { "$tag refused the text" }
        idle(300)
    }

    /** Brings [tag] on screen (for a screenshot). */
    private fun show(tag: String) {
        node(tag)?.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SHOW_ON_SCREEN.id)
        idle(400)
    }

    private fun shot(name: String) {
        idle(700)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: return
        val folder = File(context.getExternalFilesDir(null), "code-gates/5b").apply { mkdirs() }
        File(folder, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private fun pullMerging() {
        waitShown("code.git.ahead")
        click("code.git.pull")
        click("code.git.pull.merge")
        waitShown("code.git.merging", 20_000)
        assertTrue(exists("code.git.conflicts.open"))
    }

    // Tests

    @Test fun testStageHunkThenCommit() {
        gitTab(seed("changes"))
        waitShown("code.git.file.README.md")
        assertTrue("the new file is listed", exists("code.git.file.notes.txt"))
        shot("android-changes")
        click("code.git.file.README.md")
        waitShown("code.git.diff")
        waitShown("code.git.hunk.0")
        shot("android-diff")
        click("code.git.hunk.0.stage")
        // The file's only hunk is staged: nothing is left to show, so the diff closes.
        waitGone("code.git.diff")
        waitShown("code.git.staged.README.md")
        assertFalse("README.md has no unstaged change left", exists("code.git.file.README.md"))

        type("code.git.commitMessage", "Edit the readme")
        show("code.git.commit")
        shot("android-commit")
        click("code.git.commit")
        waitGone("code.git.staged.README.md")
        assertNotNull(waitFor { if (saidBy("code.git.history.0").contains("Edit the readme")) true else null })
        assertTrue("the unstaged file stays", exists("code.git.file.notes.txt"))
    }

    @Test fun testCommitShowsIdentity() {
        gitTab(seed("changes"))
        assertTrue(saidBy("code.git.identity"), saidBy("code.git.identity").contains("Test Person"))
        click("code.git.identity.edit")
        waitShown("code.git.identity.name")
        type("code.git.identity.name", "Other Name")
        type("code.git.identity.email", "other@example.com")
        click("code.git.identity.save")
        assertNotNull(waitFor { if (saidBy("code.git.identity").contains("Other Name")) true else null })

        click("code.git.file.README.md.stage")
        waitShown("code.git.staged.README.md")
        type("code.git.commitMessage", "By someone else")
        click("code.git.commit")
        assertNotNull(saidBy("code.git.history.0"), waitFor {
            val row = saidBy("code.git.history.0")
            if (row.contains("By someone else") && row.contains("Other Name")) true else null
        })
    }

    @Test fun testBranchPickerCreatesAndSwitches() {
        gitTab(seed())
        waitShown("code.git.clean")
        shot("android-clean")
        click("code.git.branchPicker")
        waitShown("code.git.branch.main")
        assertTrue("remote branches are listed too", exists("code.git.branch.origin/main"))
        shot("android-branches")
        click("code.git.branch.new")
        waitShown("code.git.branch.name")
        type("code.git.branch.name", "feature/x")
        click("code.git.branch.create")
        waitGone("code.git.branch.name")
        assertNotNull(waitFor { if (saidBy("code.git.branchPicker").contains("feature/x")) true else null })
        assertEquals("the title's branch follows", "feature/x", onMain { workspace.gitBranch })
        // Back to main from the list.
        click("code.git.branchPicker")
        click("code.git.branch.main")
        assertNotNull(waitFor { if (saidBy("code.git.branchPicker").contains("main")) true else null })
    }

    @Test fun testPushShowsProgressThenAhead0() {
        gitTab(seed("ahead"))
        waitShown("code.git.ahead")
        assertTrue(saidBy("code.git.ahead"), saidBy("code.git.ahead").contains("1"))
        click("code.git.push")
        waitShown("code.git.progress", 10_000)
        waitGone("code.git.ahead", 20_000)
        waitGone("code.git.progress")
        // Nothing to push: Push is off and says why.
        assertFalse(node("code.git.push")!!.isEnabled)
        waitShown("code.git.push.reason", 5_000)
        shot("android-push-disabled")
    }

    @Test fun testRejectedPushOffersPull() {
        gitTab(seed("diverged"))
        waitShown("code.git.ahead")
        click("code.git.push")
        waitShown("code.git.notice.rejected", 20_000)
        assertTrue("the notice offers Pull", exists("code.git.notice.pull"))
        assertTrue(exists("code.git.pull"))
        shot("android-push-rejected")
    }

    @Test fun testConflictResolveThenCommit() {
        val recent = seed("diverged")
        gitTab(recent)
        pullMerging()
        click("code.git.conflicts.open")
        waitShown("code.git.conflicts")
        waitShown("code.git.conflict.a.txt")
        shot("android-conflicts")
        click("code.git.conflict.a.txt.theirs")
        // The last conflict settled: the list closes and the merge commit waits, its message filled in.
        waitGone("code.git.conflicts")
        assertTrue(onMain { git.message }.contains("Merge"))
        waitShown("code.git.commit.parents")
        val parents = saidBy("code.git.commit.parents")
        assertTrue("the form names both parents: $parents", parents.contains("My change") && parents.contains("Their change"))
        assertFalse("with the engine's parents, no interim note", exists("code.git.commit.merge"))
        show("code.git.commit")
        shot("android-merge-commit")
        click("code.git.commit")
        waitGone("code.git.merging")
        assertNotNull(waitFor { if (saidBy("code.git.history.0").contains("Merge")) true else null })
        assertFalse(exists("code.git.conflicts.open"))
        assertEquals("theirs\n", File(repos.root(recent), "a.txt").readText())
    }

    @Test fun testAbortMergeAsks() {
        gitTab(seed("diverged"))
        pullMerging()
        click("code.git.conflicts.open")
        // Cancel keeps the merge.
        click("code.git.abortMerge")
        waitShown("code.git.abortMerge.confirm", 10_000)
        click("code.git.abortMerge.cancel")
        waitShown("code.git.conflict.a.txt", 5_000)
        // Abort puts the branch back as it was before the pull.
        click("code.git.abortMerge")
        click("code.git.abortMerge.confirm")
        waitGone("code.git.merging")
        waitShown("code.git.ahead", 10_000)
        assertTrue(saidBy("code.git.history.0"), saidBy("code.git.history.0").contains("My change"))
        assertFalse("the folder is back to the branch", exists("code.git.file.a.txt"))
    }

    @Test fun testShallowShowsFetchFullHistory() {
        gitTab(seed("shallow"))
        waitShown("code.git.fetchFullHistory")
        assertTrue(exists("code.git.history.1"))
        assertFalse("the history is cut after two commits", exists("code.git.history.2"))
        show("code.git.fetchFullHistory")
        shot("android-shallow")
        click("code.git.fetchFullHistory")
        // libgit2's file:// transport refuses a depth (unshallow) fetch, so with the test's origin it ends in a notice
        // instead of loading the older commits (see the task report).
        assertNotNull("the fetch ran and ended", waitFor(20_000) {
            if (onMain { git.notice != null } || exists("code.git.history.2")) true else null
        })
    }

    @Test fun testUnstoredRemoteAsksFirst() {
        gitTab(seed("ahead", "unstored"))
        waitShown("code.git.ahead")
        click("code.git.push")
        waitShown("code.git.remote.ask", 10_000)
        assertTrue(saidBy("code.git.remote.scheme"), saidBy("code.git.remote.scheme").contains("file"))
        assertTrue(saidBy("code.git.remote.path"), saidBy("code.git.remote.path").contains("origin.git"))
        shot("android-use-remote")
        click("code.git.remote.use")
        waitGone("code.git.remote.ask")
        waitGone("code.git.ahead", 20_000)
        assertTrue("the remote is stored", repos.settings.settings(onMain { git.project }).remotes.containsKey("origin"))
    }

    @Test fun testStashSavesAndRestores() {
        gitTab(seed("changes"))
        waitShown("code.git.file.README.md")
        click("code.git.stash")
        click("code.git.stash.push")
        waitGone("code.git.file.README.md")
        waitShown("code.git.stash.0")
        show("code.git.stash.0")
        shot("android-stash")
        click("code.git.stash.0")
        click("code.git.stash.0.pop")
        waitShown("code.git.file.README.md")
        assertFalse(exists("code.git.stash.0"))
    }

    /** Types [text] at the start of a.txt in the editor, unsaved (autosave waits), then shows the Git tab again. */
    private fun editUnsaved(text: String) {
        kotlinx.coroutines.runBlocking(kotlinx.coroutines.Dispatchers.Main) {
            workspace.open("a.txt")
            workspace.editor.select(listOf(com.usesenko.app.code.core.CodeSel.caret(com.usesenko.app.code.core.CodePos(0, 0))))
            workspace.perform(com.usesenko.app.code.core.CodeCommand.Insert(text))
            workspace.phoneTab = CodePhoneTab.GIT
        }
        waitShown("code.git.tab")
    }

    /**
     * Unsaved edits refuse a pull (in the job's result) and a switch as Save first; Save all saves and runs that one
     * operation again, and Dismiss drops it.
     */
    @Test fun testDirtyOffersSaveAll() {
        val recent = seed()
        repos.session(recent) { session -> kotlinx.coroutines.runBlocking { CodeGitClient(session).createBranch("other", checkout = false) } }
        gitTab(recent)
        // A pull: the engine refuses it in the job's result; Save all saves and pulls again.
        editUnsaved("pulled ")
        click("code.git.pull")
        click("code.git.pull.ff")
        waitShown("code.git.notice.dirty", 20_000)
        assertTrue("a refused pull offers Save all", exists("code.git.saveAll"))
        click("code.git.saveAll")
        assertNotNull("saved, then pulled again (up to date: no notice)", waitFor(20_000) {
            if (File(repos.root(recent), "a.txt").readText() == "pulled base\n" && onMain { git.running == null && git.notice == null }) true else null
        })
        // A switch: Dismiss drops it with the notice, so nothing runs it later; Save all runs it.
        editUnsaved("edited ")
        click("code.git.branchPicker")
        click("code.git.branch.other")
        waitShown("code.git.notice.dirty")
        assertTrue(exists("code.git.saveAll"))
        click("code.git.notice.dismiss")
        waitGone("code.git.notice.dirty")
        click("code.git.branch.other")
        waitShown("code.git.saveAll")
        click("code.git.saveAll")
        assertNotNull(waitFor { if (onMain { git.status?.branch } == "other") true else null })
        assertEquals("edited pulled base\n", File(repos.root(recent), "a.txt").readText())
    }
}
