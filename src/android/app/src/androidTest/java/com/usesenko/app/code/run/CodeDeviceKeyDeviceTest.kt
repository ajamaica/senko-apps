package com.usesenko.app.code.run

import android.os.Build
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.git.CodeCredentialProvider
import com.usesenko.app.code.senko.CodeShellEnvironment
import com.usesenko.app.data.repository.EnvVarRepository
import com.usesenko.app.data.ServiceIntegration
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.sandbox.RootfsManager
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.util.UUID
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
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
import org.junit.runner.RunWith

/**
 * The device key on the emulator's real Android Keystore (Phase 4 Task 7b): the wrapping key's parameters, made once,
 * made again only when the Keystore key is gone (and said so), the file in no_backup, and the seed reaching the engine
 * only through the credential provider and code_jni.c, never anywhere a Code shell, the person's variables or the logs
 * can see it. Every key here is a test key under its own alias and file, deleted after; the app's own key
 * (`senko_code_ssh`, `no_backup/code/device_ed25519.bin`) is never written. iOS twin: SenkoTests/Code/CodeDeviceKeyTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeDeviceKeyDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val tag = UUID.randomUUID().toString().take(8)
    private val alias = "senko_code_ssh_test_$tag"
    private val file = File(context.noBackupFilesDir, "code/t7b-test-$tag.bin")
    private val base = File(context.cacheDir, "t7b-$tag").apply { mkdirs() }
    private lateinit var key: CodeDeviceKey

    @Before fun setUp() {
        key = CodeDeviceKey(file, AndroidKeystoreVault(alias, strongBox = false))
    }

    @After fun tearDown() {
        key.delete()
        base.deleteRecursively()
        CodeCredentialProvider.register(context)
        CodeCoordinator.engineFolders(context).let { (state, remotes) -> CodeCoordinator.configureEngine(state, remotes) }
        assertFalse(KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.containsAlias(alias))
    }

    private fun seedOf(k: CodeDeviceKey = key) = k.withSeed { it.copyOf() }

    @Test fun testKeystoreKeyParameters() {
        assertEquals(CodeDeviceKey.Ensured.MADE, key.ensure())
        val keystore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val secret = (keystore.getEntry(alias, null) as KeyStore.SecretKeyEntry).secretKey
        assertNull("the Keystore hands out no key material", secret.encoded)
        val info = SecretKeyFactory.getInstance(secret.algorithm, "AndroidKeyStore").getKeySpec(secret, KeyInfo::class.java) as KeyInfo
        assertEquals("AES", secret.algorithm)
        assertEquals(256, info.keySize)
        assertEquals(KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT, info.purposes)
        assertArrayEquals(arrayOf(KeyProperties.BLOCK_MODE_GCM), info.blockModes)
        assertArrayEquals(arrayOf(KeyProperties.ENCRYPTION_PADDING_NONE), info.encryptionPaddings)
        assertFalse(info.isUserAuthenticationRequired)
        val level = if (Build.VERSION.SDK_INT >= 31) info.securityLevel.toString() else "insideSecureHardware=${@Suppress("DEPRECATION") info.isInsideSecureHardware}"
        val strongBox = Build.VERSION.SDK_INT >= 28 && context.packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_STRONGBOX_KEYSTORE)
        Log.i("T7b", "keystore key: AES-256 GCM NoPadding, purposes=${info.purposes}, securityLevel=$level (0 software, 1 TEE, 2 StrongBox), strongBoxFeature=$strongBox, sdk=${Build.VERSION.SDK_INT}")
        InstrumentationRegistry.getInstrumentation().sendStatus(0, android.os.Bundle().apply {
            putString("stream", "T7b keystore securityLevel=$level strongBoxFeature=$strongBox sdk=${Build.VERSION.SDK_INT}\n")
        })
        assertEquals(CodeDeviceKey.FILE_BYTES, file.length().toInt())
    }

    @Test fun testTheAppsKeyIsTheReconciledOne() {
        val app = CodeDeviceKey.app(context)
        assertEquals(File(context.noBackupFilesDir, "code/device_ed25519.bin"), app.file)
        assertEquals("senko_code_ssh", CodeDeviceKey.ALIAS)
        val files = context.filesDir.canonicalPath + "/"
        assertFalse("never under files/, which the runtime mounts", app.file.canonicalPath.startsWith(files))
        assertFalse(app.file.canonicalPath.startsWith(context.cacheDir.canonicalPath + "/"))
        assertEquals("the machines live in Code's app data", File(CodeStore.application(context).appData, "build-machines.json"),
            File(BuildMachineStore.application(context).root, BuildMachineStore.FILE_NAME))
    }

    @Test fun testEnsureIsIdempotentAndResetMakesANewKey() {
        assertNull(seedOf())
        assertEquals(CodeDeviceKey.Ensured.MADE, key.ensure())
        val first = seedOf()!!
        assertEquals(32, first.size)
        assertEquals(CodeDeviceKey.Ensured.EXISTING, key.ensure())
        assertArrayEquals(first, seedOf())
        assertArrayEquals("another instance on the same file and alias", first,
            seedOf(CodeDeviceKey(file, AndroidKeystoreVault(alias, strongBox = false))))
        key.reset()
        assertFalse(first.contentEquals(seedOf()!!))
    }

    @Test fun testLostKeystoreKeyMakesANewKeyAndSaysSo() {
        key.importSeed(SEED)
        KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(alias)
        assertNull("the provider never makes a key", seedOf())
        assertTrue(file.isFile)
        assertEquals(CodeDeviceKey.Ensured.REPLACED, key.ensure())
        val made = seedOf()!!
        assertFalse(made.contentEquals(SEED))
        assertEquals(CodeDeviceKey.Ensured.EXISTING, key.ensure())
    }

    @Test fun testBrokenKeystoreIsRefused() {
        val broken = object : CodeKeyVault {
            override fun existing(): SecretKey? = throw java.security.KeyStoreException("down")
            override fun create(): SecretKey = throw java.security.KeyStoreException("down")
            override fun delete() = Unit
        }
        val fresh = File(base, "fresh.bin")
        try {
            CodeDeviceKey(fresh, broken).ensure()
            fail("refused")
        } catch (_: CodeDeviceKey.Unavailable) {
        }
        assertFalse("no key is made", fresh.exists())
    }

    /**
     * The engine builds the public key from the seed the provider hands it through code_jni.c (on this caller's thread:
     * SE_SSH_PUBLIC_KEY), and the seed is then nowhere it could leak: the copied line, the person's variables, the Code
     * shell's environment, the app's log file (logging on, a probe line proving it captured this run) and logcat.
     */
    @Test fun testDeviceKeyNeverInRuntimeOrLogs() {
        key.importSeed(SEED)
        CodeCoordinator.configureEngine(File(base, "state"), null)
        assertTrue(CodeNative.setCredentialProvider(CodeCredentialProvider(deviceKey = { key }) { null }))
        val loggingWas = AppLogger.isEnabled(context)
        AppLogger.init(context)
        AppLogger.setEnabled(context, true)
        val copied = mutableListOf<String>()
        try {
            AppLogger.info("T7b", "probe-$tag")
            val store = BuildMachineStore(File(base, "machines"))
            val model = BuildMachinesModel(store, CodeBuildMachineEngine({ true }), ensureKey = { key.ensure() }, comment = "senko-test",
                copy = { copied.add(it) })
            runBlocking { model.load() }
            val ready = model.key.value as BuildMachinesModel.KeyState.Ready
            val blob = byteArrayOf(0, 0, 0, 11) + "ssh-ed25519".toByteArray() + byteArrayOf(0, 0, 0, 32) + PUBLIC_KEY
            assertEquals("ssh-ed25519 " + Base64.encodeToString(blob, Base64.NO_WRAP) + " senko-test", ready.key.openssh)
            val digest = Base64.encodeToString(MessageDigest.getInstance("SHA-256").digest(blob), Base64.NO_WRAP or Base64.NO_PADDING)
            assertEquals("SHA256:$digest", ready.key.fingerprint)
            model.copyKey()
            store.save(BuildMachine(name = "Probe", host = "127.0.0.1", port = 9, user = "me"))
            runBlocking { model.test(store.machines.value.single().id) }
        } finally {
            AppLogger.setEnabled(context, loggingWas)
        }
        val forms = seedForms()
        fun clean(where: String, text: String) = forms.forEach { assertFalse("the seed is in $where", text.contains(it)) }
        clean("the copied text", copied.joinToString("\n"))
        val variables = EnvVarRepository(context).allAsDict()
        clean("the person's variables", variables.entries.joinToString("\n") { "${it.key}=${it.value}" })
        val shell = CodeShellEnvironment.allowed(CodeShellEnvironment.forProject(SandboxKernel.customEnvironment + variables,
            ServiceIntegration.catalog(context), "/var/senko/code-home/t7b"))
        clean("a Code shell's environment", shell.entries.joinToString("\n") { "${it.key}=${it.value}" })
        assertTrue("no SSH variable in a Code shell", shell.keys.none { "SSH" in it.uppercase() })
        val logs = AppLogger.listLogFiles().joinToString("\n") { runCatching { it.readText() }.getOrDefault("") }
        assertTrue("the log file captured this run", logs.contains("probe-$tag"))
        clean("the app's log file", logs)
        val raw = AppLogger.listLogFiles().map { it.readBytes() }
        assertTrue("raw seed bytes in a log file", raw.none { bytes -> bytes.toList().windowed(SEED.size).any { it == SEED.toList() } })
        val logcat = Runtime.getRuntime().exec(arrayOf("logcat", "-d", "-v", "brief")).inputStream.bufferedReader().readText()
        clean("logcat", logcat)
        clean("the machines file", File(base, "machines/build-machines.json").readText())
    }

    /** build-machines.json and the seed's file are outside every folder the runtime binds, and outside its image. */
    @Test fun testMachinesAndKeyAreOutsideEveryShellMount() {
        val paths = listOf(
            File(BuildMachineStore.application(context).root, BuildMachineStore.FILE_NAME).canonicalPath,
            CodeDeviceKey.app(context).file.canonicalPath,
        )
        val session = "t7b-mount-probe-$tag"
        val sources = ExecutionCoordinator.fileMounts(context, session).map { it.source } +
            SandboxKernel.bindMounts.values.map { File(it).canonicalPath } +
            listOf(RootfsManager.getInstance(context).rootfsDir.canonicalPath, CodeStore.application(context).library.canonicalPath)
        assertTrue(sources.size >= 9)
        for (path in paths) for (source in sources) {
            assertFalse("$source would show $path", path == source || path.startsWith("$source/"))
        }
        File(context.filesDir, "senko-sessions/$session").deleteRecursively()
    }

    private fun seedForms(): List<String> {
        val hex = SEED.joinToString("") { "%02x".format(it) }
        return listOf(hex, hex.uppercase(), Base64.encodeToString(SEED, Base64.NO_WRAP),
            Base64.encodeToString(SEED, Base64.NO_WRAP or Base64.NO_PADDING),
            Base64.encodeToString(SEED, Base64.NO_WRAP or Base64.URL_SAFE or Base64.NO_PADDING), SEED.contentToString())
    }

    companion object {
        /** RFC 8032 test 2: the loopback server's test key (scripts/tests/code_ssh_test_server.sh), never a device's. */
        val SEED: ByteArray = hex("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb")
        val PUBLIC_KEY: ByteArray = hex("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c")

        fun hex(text: String): ByteArray = text.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    }
}
