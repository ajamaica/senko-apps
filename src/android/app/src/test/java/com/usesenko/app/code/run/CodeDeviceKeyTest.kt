package com.usesenko.app.code.run

import com.usesenko.app.BuildConfig
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.git.CodeCredentialProvider
import java.io.File
import java.nio.file.Files
import java.security.KeyStoreException
import java.security.SecureRandom
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/**
 * The device key's file and its rules on the JVM, with a vault that keeps an AES key in memory in place of the Android
 * Keystore (the Keystore itself is checked on the device, CodeDeviceKeyDeviceTest): the seed is 32 random bytes kept only as
 * AES-GCM ciphertext, made once, made again (and said so) only when the file can't be opened with the vault's key, and
 * never made when the vault fails. The credential provider lends it to the engine for the seed request only.
 * iOS twin: SenkoTests/Code/CodeDeviceKeyTests.swift.
 */
class CodeDeviceKeyTest {
    private lateinit var base: File

    @Before fun setUp() { base = Files.createTempDirectory("CodeDeviceKeyTest").toFile() }

    @After fun tearDown() { base.deleteRecursively() }

    /** An in-memory vault; [failing] makes every use throw as a broken Keystore does. */
    private class MemoryVault : CodeKeyVault {
        var key: SecretKey? = null
        var failing = false
        var created = 0

        override fun existing(): SecretKey? { if (failing) throw KeyStoreException("down"); return key }

        override fun create(): SecretKey {
            if (failing) throw KeyStoreException("down")
            created += 1
            return KeyGenerator.getInstance("AES").apply { init(256) }.generateKey().also { key = it }
        }

        override fun delete() { if (failing) throw KeyStoreException("down"); key = null }
    }

    private fun seedOf(key: CodeDeviceKey): ByteArray? = key.withSeed { it.copyOf() }

    /** Test-only seed source: first the known seed, then distinct seeds for any reset/replacement. */
    private class SeedSequence : SecureRandom() {
        private var generation = 0

        override fun nextBytes(bytes: ByteArray) {
            check(bytes.size == SEED.size && generation < 256)
            SEED.copyInto(bytes)
            bytes[0] = (bytes[0].toInt() xor generation++).toByte()
        }
    }

    /** Exercise the normal generation and encryption path in both debug and release. */
    private fun seededKey(file: File, vault: CodeKeyVault): CodeDeviceKey =
        CodeDeviceKey(file, vault, random = SeedSequence()).also {
            assertEquals(CodeDeviceKey.Ensured.MADE, it.ensure())
            assertArrayEquals(SEED, seedOf(it))
        }

    @Test fun testEnsureIsIdempotent() {
        val vault = MemoryVault()
        val key = CodeDeviceKey(File(base, "code/device_ed25519.bin"), vault, random = SeedSequence())
        assertNull("no key before ensure", seedOf(key))
        assertEquals(CodeDeviceKey.Ensured.MADE, key.ensure())
        val first = seedOf(key)!!
        assertEquals(32, first.size)
        assertFalse(first.all { it == 0.toByte() })
        assertEquals(CodeDeviceKey.Ensured.EXISTING, key.ensure())
        assertArrayEquals("two ensure() calls keep the same seed", first, seedOf(key))
        assertEquals(1, vault.created)
        key.reset()
        val second = seedOf(key)!!
        assertFalse("reset() makes a new one", first.contentEquals(second))
        assertArrayEquals(second, seedOf(CodeDeviceKey(File(base, "code/device_ed25519.bin"), vault)))
    }

    @Test fun testFileHoldsOnlyCiphertext() {
        val vault = MemoryVault()
        val file = File(base, "device_ed25519.bin")
        val key = seededKey(file, vault)
        val bytes = file.readBytes()
        assertEquals(CodeDeviceKey.FILE_BYTES, bytes.size)
        assertFalse("the seed is not in the file", bytes.toList().windowed(8).any { it == SEED.take(8) })
        assertArrayEquals(SEED, seedOf(key))
        assertEquals("only the file is left behind: no temporary file", listOf(file.name), base.list()!!.toList())
        assertEquals("the key describes nothing of its seed", "CodeDeviceKey", key.toString())
    }

    @Test fun testUnreadableFileMakesANewKeyAndSaysSo() {
        val vault = MemoryVault()
        val file = File(base, "device_ed25519.bin")
        seededKey(file, vault)
        // The Keystore's key is gone (cleared app data, a restored phone): the file can't be opened.
        vault.key = null
        val key = CodeDeviceKey(file, vault)
        assertNull("the provider never makes a key", seedOf(key))
        assertTrue("the provider never replaces the file", file.isFile)
        assertEquals(CodeDeviceKey.Ensured.REPLACED, key.ensure())
        val made = seedOf(key)!!
        assertFalse(made.contentEquals(SEED))
        assertEquals(CodeDeviceKey.Ensured.EXISTING, key.ensure())

        // Another key in the vault (the file was written under a key since deleted and made again): also replaced.
        val other = MemoryVault()
        other.create()
        assertEquals(CodeDeviceKey.Ensured.REPLACED, CodeDeviceKey(file, other).ensure())
        // A damaged file.
        file.writeBytes(byteArrayOf(1, 2, 3))
        assertEquals(CodeDeviceKey.Ensured.REPLACED, CodeDeviceKey(file, other).ensure())
    }

    @Test fun testBrokenKeystoreRefusesAndKeepsTheKey() {
        val vault = MemoryVault()
        val file = File(base, "device_ed25519.bin")
        val key = seededKey(file, vault)
        val before = file.readBytes()
        vault.failing = true
        try {
            key.ensure()
            fail("a failing Keystore is refused, not worked around")
        } catch (refused: CodeDeviceKey.Unavailable) {
            assertFalse(refused.toString().contains(SEED.joinToString("") { "%02x".format(it) }))
        }
        assertArrayEquals("nothing replaced while the Keystore is down", before, file.readBytes())
        assertNull(seedOf(key))
        vault.failing = false
        assertArrayEquals("the same key once the Keystore answers again", SEED, seedOf(key))

        // Reading the Keystore fails while making a key would work (a Keystore busy or locked for a moment): still refused,
        // never a new key in place of the one machines know.
        val readFails = object : CodeKeyVault {
            override fun existing(): SecretKey? = throw KeyStoreException("busy")
            override fun create(): SecretKey = vault.create()
            override fun delete() = vault.delete()
        }
        try {
            CodeDeviceKey(file, readFails).ensure()
            fail("a failed read is refused, not replaced")
        } catch (_: CodeDeviceKey.Unavailable) {
        }
        assertArrayEquals(before, file.readBytes())

        // No key yet and a failing Keystore: nothing is made and no file is written.
        val fresh = File(base, "fresh.bin")
        val down = MemoryVault().apply { failing = true }
        try {
            CodeDeviceKey(fresh, down).ensure()
            fail("refused")
        } catch (_: CodeDeviceKey.Unavailable) {
        }
        assertFalse(fresh.exists())
    }

    /**
     * The Android Keystore reports most failures of `Cipher.init` as some `InvalidKeyException` (keystore2's
     * KeyStoreCryptoOperationUtils.getInvalidKeyException: a plain one, "Keystore operation failed", for anything it doesn't
     * classify, such as a busy or failing backend; UserNotAuthenticatedException for LOCKED/UNINITIALIZED; KeyExpired /
     * KeyNotYetValid). None of them says the key is gone, so none may replace it: refused, file and Keystore untouched.
     */
    @Test fun testTransientKeystoreErrorsNeverReplaceTheKey() {
        val vault = MemoryVault()
        val file = File(base, "device_ed25519.bin")
        seededKey(file, vault)
        val before = file.readBytes()
        val wrapping = vault.key
        for (error in listOf<Exception>(
            java.security.InvalidKeyException("Keystore operation failed"),
            android.security.keystore.UserNotAuthenticatedException(),
            android.security.keystore.KeyExpiredException(),
            android.security.keystore.KeyNotYetValidException(),
            java.security.ProviderException("keystore busy"),
            java.security.InvalidAlgorithmParameterException("Invalid IV"),
        )) {
            val key = CodeDeviceKey(file, vault, openForDecrypt = { _, _, _ -> throw error })
            assertNull("$error: no seed", seedOf(key))
            try {
                key.ensure()
                fail("$error must be refused, not taken for a lost key")
            } catch (_: CodeDeviceKey.Unavailable) {
            }
            assertArrayEquals("$error: the file is untouched", before, file.readBytes())
            assertTrue("$error: the Keystore key is untouched", vault.key === wrapping)
            assertEquals("$error: no key was made", 1, vault.created)
        }
        assertArrayEquals("the same key once the Keystore answers again", SEED, seedOf(CodeDeviceKey(file, vault)))

        // The real cipher refusing a key it can't use (a plain InvalidKeyException from Cipher.init, no seam): also refused.
        // Before fix round 1 this replaced the device key.
        val odd = object : CodeKeyVault {
            val key = javax.crypto.spec.SecretKeySpec(ByteArray(16) { 1 }, "HmacSHA256")
            override fun existing(): SecretKey = key
            override fun create(): SecretKey = vault.create()
            override fun delete() = vault.delete()
        }
        try {
            CodeDeviceKey(file, odd).ensure()
            fail("a key the cipher refuses is not a lost key")
        } catch (_: CodeDeviceKey.Unavailable) {
        }
        assertArrayEquals(before, file.readBytes())
        assertEquals(1, vault.created)
    }

    /** Only a key the Keystore says is permanently invalid (or a tag that fails, or no key, or a damaged file) is gone. */
    @Test fun testPermanentlyInvalidatedKeyIsReplaced() {
        val vault = MemoryVault()
        val file = File(base, "device_ed25519.bin")
        seededKey(file, vault)
        val gone = CodeDeviceKey(file, vault, openForDecrypt = { _, _, _ -> throw android.security.keystore.KeyPermanentlyInvalidatedException() })
        assertNull("the provider never replaces", seedOf(gone))
        assertEquals(CodeDeviceKey.Ensured.REPLACED, gone.ensure())
        assertEquals(2, vault.created)
        val made = seedOf(CodeDeviceKey(file, vault))!!
        assertFalse(made.contentEquals(SEED))
    }

    @Test fun testWithSeedWipesItsCopy() {
        val key = seededKey(File(base, "k.bin"), MemoryVault())
        var lent: ByteArray? = null
        key.withSeed { lent = it }
        assertTrue("the lent array is zeroed after the block", lent!!.all { it == 0.toByte() })
        try {
            key.withSeed { throw IllegalStateException("boom") }
            fail("the block's failure goes to the caller")
        } catch (_: IllegalStateException) {
        }
    }

    @Test fun testRespondGivesTheSeedOnlyForTheSeedRequest() {
        val key = seededKey(File(base, "k.bin"), MemoryVault())
        val provider = CodeCredentialProvider(deviceKey = { key }) { "ghp_TOKEN0123456789" }
        val seedRequest = """{"kind":"sshSeed","purpose":"ssh","project":0}""".toByteArray()
        val given = provider.credential(CodeNative.CRED_SSH_SEED, seedRequest)
        assertNotNull(given)
        assertArrayEquals(SEED, given)
        assertArrayEquals("a project's job asks the same way", SEED,
            provider.credential(CodeNative.CRED_SSH_SEED, """{"kind":"sshSeed","purpose":"ssh","project":3}""".toByteArray()))
        for (request in listOf(
            """{"kind":"githubToken","purpose":"ssh","project":0}""",
            """{"kind":"sshSeed","purpose":"push","project":0}""",
            """{"kind":"sshSeed","project":0}""",
            "not json", "",
        )) {
            assertNull(request, provider.credential(CodeNative.CRED_SSH_SEED, request.toByteArray()))
        }
        val tokenRequest = """{"kind":"githubToken","url":"https://github.com/x.git","host":"github.com","purpose":"push","project":0}"""
        assertNull("a seed request kind never gets the token", provider.credential(CodeNative.CRED_SSH_SEED, tokenRequest.toByteArray()))
        assertEquals("a token request never gets the seed", "ghp_TOKEN0123456789",
            provider.credential(CodeNative.CRED_GITHUB_TOKEN, tokenRequest.toByteArray())?.toString(Charsets.US_ASCII))
        assertNull(provider.credential(CodeNative.CRED_GITHUB_TOKEN, seedRequest))
        assertNull("no device key: none", CodeCredentialProvider(deviceKey = { null }) { null }.credential(CodeNative.CRED_SSH_SEED, seedRequest))
        assertNull("a device key not made yet: none",
            CodeCredentialProvider(deviceKey = { CodeDeviceKey(File(base, "absent.bin"), MemoryVault()) }) { null }.credential(CodeNative.CRED_SSH_SEED, seedRequest))
        assertFalse("asking never makes a key", File(base, "absent.bin").exists())
    }

    @Test fun testSeedImportIsDebugOnly() {
        val vault = MemoryVault()
        val file = File(base, "import.bin")
        val key = CodeDeviceKey(file, vault)
        if (BuildConfig.DEBUG) {
            key.importSeed(SEED)
            assertArrayEquals(SEED, seedOf(key))
            assertEquals(1, vault.created)
        } else {
            fun refused() {
                try {
                    key.importSeed(SEED)
                    fail("release must refuse seed import")
                } catch (_: IllegalStateException) {
                }
            }
            refused()
            assertFalse(file.exists())
            assertNull(vault.key)
            assertEquals(0, vault.created)
            assertEquals(CodeDeviceKey.Ensured.MADE, key.ensure())
            val before = file.readBytes()
            val wrapping = vault.key
            val seed = seedOf(key)
            refused()
            assertArrayEquals("release import cannot overwrite ciphertext", before, file.readBytes())
            assertTrue("release import cannot replace the vault key", wrapping === vault.key)
            assertEquals(1, vault.created)
            assertArrayEquals(seed, seedOf(key))
        }
    }

    @Test fun testCommentNamesTheDevice() {
        assertEquals("senko-Pixel-8-Pro", CodeDeviceKey.comment("Pixel 8 Pro"))
        assertEquals("senko-Ana-s-phone", CodeDeviceKey.comment("Ana’s phone!"))
        assertEquals("senko", CodeDeviceKey.comment("日本"))
        assertEquals("senko-a.b_c", CodeDeviceKey.comment("a.b_c"))
        assertEquals(64, CodeDeviceKey.comment("x".repeat(200)).length)
    }

    companion object {
        /** RFC 8032 test 2's secret: the loopback server's test key (scripts/tests/code_ssh_test_server.sh), never a device's. */
        val SEED: ByteArray = "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb".chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    }
}
