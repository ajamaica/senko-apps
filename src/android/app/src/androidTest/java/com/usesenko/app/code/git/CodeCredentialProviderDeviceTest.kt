package com.usesenko.app.code.git

import android.util.Base64
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.BuildConfig
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeNative
import java.io.File
import java.security.MessageDigest
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/**
 * The JNI credential trampoline on a device (Phase 4 Task 4a): SE_CONFIGURE with the state folder and the test remotes'
 * folder, then a real engine call that asks the provider (SE_SSH_PUBLIC_KEY asks for the seed; no network). The answer
 * travels Kotlin → code_jni.c → the core, which builds the public key from it; the array the provider returned is wiped
 * by the shim. Then the app's own provider over a device key that was never made answers none: "auth". iOS twin:
 * SenkoTests/Code/CodeCredentialProviderTests.swift.
 */
class CodeCredentialProviderDeviceTest {
    private val context = ApplicationProvider.getApplicationContext<android.app.Application>()
    private lateinit var base: File

    @Before fun setUp() {
        base = File(context.cacheDir, "code-cred-${UUID.randomUUID()}").also { it.mkdirs() }
    }

    @After fun tearDown() {
        CodeCredentialProvider.register(context)
        CodeCoordinator.engineFolders(context).let { (state, remotes) -> CodeCoordinator.configureEngine(state, remotes) }
        base.deleteRecursively()
    }

    @Test fun engineAsksTheProviderThroughTheTrampoline() {
        val state = File(base, "state")
        val remotes = File(base, "remotes")
        CodeCoordinator.configureEngine(state, remotes)
        assertTrue(state.isDirectory)

        val asks = mutableListOf<Pair<Int, String>>()
        var returned: ByteArray? = null
        assertTrue(CodeNative.setCredentialProvider { kind, request ->
            asks += kind to request.toString(Charsets.UTF_8)
            SEED.copyOf().also { returned = it }
        })
        val output = CodeNative.run(CodeNative.SSH_PUBLIC_KEY, 0, 0, """{"comment":"senko-test"}""".toByteArray())
        val key = Json.parseToJsonElement(output.text()).jsonObject
        val blob = byteArrayOf(0, 0, 0, 11) + "ssh-ed25519".toByteArray() + byteArrayOf(0, 0, 0, 32) + PUBLIC_KEY
        assertEquals("ssh-ed25519 " + Base64.encodeToString(blob, Base64.NO_WRAP) + " senko-test", key["openssh"]!!.jsonPrimitive.content)
        val digest = Base64.encodeToString(MessageDigest.getInstance("SHA-256").digest(blob), Base64.NO_WRAP or Base64.NO_PADDING)
        assertEquals("SHA256:$digest", key["fingerprint"]!!.jsonPrimitive.content)
        assertEquals(1, asks.size)
        assertEquals(CodeNative.CRED_SSH_SEED, asks[0].first)
        assertEquals(Json.parseToJsonElement("""{"kind":"sshSeed","purpose":"ssh","project":0}"""), Json.parseToJsonElement(asks[0].second))
        val answer = returned ?: error("the provider was not asked")
        assertTrue("the shim wiped the provider's array", answer.all { it == 0.toByte() })
        assertFalse(output.text().contains(SEED.joinToString("") { "%02x".format(it) }))

        // The app's provider with a device key that was never made (a test file and alias, so the emulator's own key, if
        // Settings › Build machines made one, is not read): the engine hears "none".
        val absent = com.usesenko.app.code.run.CodeDeviceKey(File(base, "absent.bin"),
            com.usesenko.app.code.run.AndroidKeystoreVault("senko_code_ssh_absent_${UUID.randomUUID()}", strongBox = false))
        assertTrue(CodeCredentialProvider.register(context, absent))
        try {
            CodeNative.run(CodeNative.SSH_PUBLIC_KEY, 0, 0, "{}".toByteArray())
            fail("no seed should be auth")
        } catch (refused: CodeNative.BridgeException) {
            assertEquals("auth", refused.code)
        }
        assertEquals("the test provider is gone", 1, asks.size)
    }

    /** The state folder is in no_backup (never under files/, which the runtime mounts); test remotes only when asked. */
    @Test fun configurationFolders() {
        val folders = CodeCoordinator.engineFolders(context, testRemotes = false)
        assertEquals(File(context.noBackupFilesDir, "code/engine"), folders.first)
        assertNull(folders.second)
        assertFalse(folders.first.canonicalPath.startsWith(context.filesDir.canonicalPath + "/"))
        assertFalse(folders.first.canonicalPath.startsWith(context.cacheDir.canonicalPath + "/"))
        val asked = CodeCoordinator.engineFolders(context, testRemotes = true)
        if (BuildConfig.DEBUG) assertEquals(File(context.noBackupFilesDir, "code/test-remotes"), asked.second) else assertNull(asked.second)
    }

    private companion object {
        /** RFC 8032 test 1: the seed and its Ed25519 public key. */
        val SEED = hex("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
        val PUBLIC_KEY = hex("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")

        fun hex(text: String) = ByteArray(text.length / 2) { text.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
    }
}
