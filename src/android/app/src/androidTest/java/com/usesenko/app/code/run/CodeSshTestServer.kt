package com.usesenko.app.code.run

import android.content.Context
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.git.CodeCredentialProvider
import java.io.File
import java.util.UUID
import org.junit.Assume.assumeTrue

/**
 * The loopback build machine the build-machine device tests talk to: `scripts/tests/code_ssh_test_server.sh` on the Mac
 * (the engine's `code_ssh_test_server` example, which authorizes only the RFC 8032 test-2 key), reached from the emulator
 * through `adb -s emulator-5614 reverse tcp:<port> tcp:<port>`. The runner passes what server.json says as instrumentation
 * arguments: `codeSshPort`, `codeSshFingerprintA`, `codeSshFingerprintB`, and `codeSshHostKey` (`A` or `B`: which host key
 * the server shows right now; the Mac side switches it between runs, `<state>/control`). Without them the tests that need
 * the server are skipped. Nothing here reaches anything but 127.0.0.1.
 *
 * Each test gets its own engine state folder (pins), its own device key (a test alias and file, the test seed imported
 * through the real Keystore) and the provider over that key; [close] deletes them and puts the app's provider and folders
 * back, so nothing is left that a later run could take for the person's.
 */
class CodeSshTestServer(val context: Context) {
    private val arguments = InstrumentationRegistry.getArguments()
    val port: Int? = arguments.getString("codeSshPort")?.toIntOrNull()
    val fingerprintA: String? = arguments.getString("codeSshFingerprintA")
    val fingerprintB: String? = arguments.getString("codeSshFingerprintB")
    val hostKey: String? = arguments.getString("codeSshHostKey")

    private val tag = UUID.randomUUID().toString().take(8)
    val base = File(context.cacheDir, "t7b-ssh-$tag").apply { mkdirs() }
    val stateDir = File(base, "engine")
    val alias = "senko_code_ssh_test_$tag"
    val key = CodeDeviceKey(File(context.noBackupFilesDir, "code/t7b-test-$tag.bin"), AndroidKeystoreVault(alias, strongBox = false))

    /** Skips the calling test unless the server is up and shows host key [shows]. */
    fun require(shows: String) {
        assumeTrue("needs the loopback SSH server (codeSshPort)", port != null && fingerprintA != null && fingerprintB != null)
        assumeTrue("needs the server on host key $shows", hostKey == shows)
    }

    /** The engine on this test's state folder, the provider on this test's key ([seed] imported; null: a key made here). */
    fun configure(seed: ByteArray? = CodeDeviceKeyDeviceTest.SEED, provider: CodeNative.CredentialProvider? = null) {
        if (seed != null) key.importSeed(seed) else key.ensure()
        CodeCoordinator.configureEngine(stateDir, null)
        check(CodeNative.setCredentialProvider(provider ?: CodeCredentialProvider(deviceKey = { key }) { null }))
    }

    fun machine(name: String = "Loopback", user: String = "me") =
        BuildMachine(name = name, host = "127.0.0.1", port = port ?: 9, user = user, workFolder = BuildMachine.DEFAULT_WORK_FOLDER)

    fun close() {
        key.delete()
        base.deleteRecursively()
        CodeCredentialProvider.register(context)
        CodeCoordinator.engineFolders(context).let { (state, remotes) -> CodeCoordinator.configureEngine(state, remotes) }
    }
}
