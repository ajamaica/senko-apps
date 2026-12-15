package com.usesenko.app.code.git

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.code.run.BuildMachineHostKey
import com.usesenko.app.code.run.CodeBuildMachineEngine
import com.usesenko.app.code.run.CodeHostKeyQuestion
import com.usesenko.app.code.run.CodeSshTestServer
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import com.usesenko.app.code.senko.CodeSenkoFixture
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Phase 4 final fix wave, part B (rulings 8 and 10): an SSH remote's host key met by the Git tab's own fetch is asked with
 * the shared host-key sheet's question (what the engine saw), and Trust pins exactly the question that was on screen: a
 * different one pins nothing. The remote is the loopback SSH server (`scripts/tests/code_ssh_test_server.sh`, reached
 * through `adb reverse`); without it the test is skipped. Nothing leaves 127.0.0.1.
 */
@RunWith(AndroidJUnit4::class)
class CodeGitHostKeyDeviceTest {
    private val fx = CodeSenkoFixture("GitHostKey")
    private val server = CodeSshTestServer(fx.context)
    private val settings get() = CodeProjectSettingsStore.application(fx.context)

    @After fun tearDown() {
        server.close()
        fx.tearDown()
    }

    @Test fun testUnknownServerKeyAsksAndTrustPinsOnlyTheShownQuestion() {
        server.require("A")
        server.configure()
        val recent = fx.project(mapOf("a.txt" to "one\n"))
        CodeGitTestRepos.initRepository(fx.root(recent), bare = false)
        val (model, host) = fx.workspace(recent, settings = settings)
        CodeGitTestRepos.stage(host.session!!, "a.txt")
        CodeGitTestRepos.commit(host.session!!, "init")
        settings.update(recent.id) {
            it.copy(commitIdentity = CodeGitTestRepos.AUTHOR, remotes = mapOf("origin" to "ssh://me@127.0.0.1:${server.port}/repo.git"))
        }
        val git = waitFor(20_000) { onMain { model.git } } ?: throw AssertionError("no Git model")
        onMain { git.hostKeys = CodeBuildMachineEngine({ true }) }
        runBlocking(Dispatchers.Main) { git.refresh() }

        onMain { git.fetch() }
        val shown = waitFor(30_000) { onMain { git.hostKey } } ?: throw AssertionError("no host-key question: ${onMain { git.notice?.kind }}")
        assertEquals(CodeHostKeyQuestion.Unknown(BuildMachineHostKey("127.0.0.1", server.port!!, server.fingerprintA!!)), shown)
        assertEquals("hostKey", onMain { git.notice?.kind })

        // A question that isn't the one on screen pins nothing; the sheet keeps its own.
        val other = CodeHostKeyQuestion.Unknown(BuildMachineHostKey("127.0.0.1", server.port!!, server.fingerprintB!!))
        runBlocking(Dispatchers.Main) { git.trustHostKey(other) }
        assertEquals(shown, onMain { git.hostKey })

        runBlocking(Dispatchers.Main) { git.trustHostKey(shown) }
        assertNull(onMain { git.hostKey })
        assertEquals("hostKeyTrusted", onMain { git.notice?.kind })

        // Tried again: the key is known now (whatever the server answers next, it isn't the host-key question).
        waitFor(10_000) { onMain { if (git.running == null) true else null } }
        onMain { git.fetch() }
        waitFor(30_000) { onMain { if (git.running == null && git.notice?.kind != "hostKeyTrusted") true else null } }
        assertNull(onMain { git.hostKey })
        assertNotEquals("hostKey", onMain { git.notice?.kind })
    }
}
