package com.usesenko.app.code.run

import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeGitError
import com.usesenko.app.code.core.CodeJobFailureBody
import com.usesenko.app.code.core.CodeNative
import java.io.File
import java.nio.file.Files
import java.util.Collections
import java.util.UUID
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.int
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
 * Settings › Build machines (Phase 4 Task 7b): the machines' rules and their file in Code's app data, and the screen's
 * model against a stubbed engine: a first connection shows the host's fingerprint and pins it only on Trust, a changed
 * key never offers Trust, Copy copies the public key's line and nothing else, and a device key that had to be made again
 * says so. Plain JVM. iOS twin: SenkoTests/Code/BuildMachineStoreTests.swift.
 */
class BuildMachineStoreTest {
    private lateinit var base: File

    @Before fun setUp() { base = Files.createTempDirectory("BuildMachineStoreTest").toFile() }

    @After fun tearDown() { base.deleteRecursively() }

    private fun machine(name: String = "Mac mini", host: String = "mac.local", port: Int = 22, user: String = "me",
                        workFolder: String = "~/senko-builds") = BuildMachine(UUID.randomUUID(), name, host, port, user, workFolder)

    // Rules

    @Test fun testValidateWorkFolder() {
        val store = BuildMachineStore(base)
        for (unsafe in listOf("/", "~", "~/", "\$HOME", "relative/x", "", "/.", "~/./", "/a/../b", "~/..", "/a\u0000b", "~/a\nb")) {
            assertEquals(unsafe, listOf(BuildMachineIssue.WORK_FOLDER_UNSAFE), store.validate(machine(workFolder = unsafe)))
        }
        for (safe in listOf("~/senko-builds", "/Users/me/builds", "~/a/./b", "/srv/build machines")) {
            assertEquals(safe, emptyList<BuildMachineIssue>(), store.validate(machine(workFolder = safe)))
        }
        assertEquals(listOf(BuildMachineIssue.WORK_FOLDER_UNSAFE), store.validate(machine(workFolder = "/" + "a".repeat(1024))))
    }

    @Test fun testValidateHostAndPort() {
        val store = BuildMachineStore(base)
        for (bad in listOf("", "a b", "host:22", "me@host", "-oProxyCommand=x", "a..b", "-a.b", "a-.b", "[mac.local]", "mäc.local",
            "a".repeat(64) + ".com", "a.".repeat(127) + "ab", "1.2.3.4.5:1", "::g", "[::1")) {
            assertEquals(bad, listOf(BuildMachineIssue.BAD_HOST), store.validate(machine(host = bad)))
        }
        for (good in listOf("mac.local", "MAC.Local.", "192.168.1.20", "::1", "[fe80::1]", "build-1.example.com", "localhost")) {
            assertEquals(good, emptyList<BuildMachineIssue>(), store.validate(machine(host = good)))
        }
        for (port in listOf(0, 70000, -1, 65536)) assertEquals("$port", listOf(BuildMachineIssue.BAD_PORT), store.validate(machine(port = port)))
        for (port in listOf(1, 22, 2222, 65535)) assertEquals("$port", emptyList<BuildMachineIssue>(), store.validate(machine(port = port)))
    }

    @Test fun testNormalizedHostIsTheEngines() {
        assertEquals("mac.local", BuildMachine.normalizedHost("MAC.Local."))
        assertEquals("192.168.1.20", BuildMachine.normalizedHost("192.168.1.20"))
        assertEquals("::1", BuildMachine.normalizedHost("[0:0:0:0:0:0:0:1]"))
        assertEquals("fe80::1", BuildMachine.normalizedHost("FE80:0:0::1"))
        assertEquals("2001:db8::1:0:0:1", BuildMachine.normalizedHost("2001:db8:0:0:1:0:0:1"))
        assertEquals("2001:db8:0:1:1:1:1:1", BuildMachine.normalizedHost("2001:db8::1:1:1:1:1"))
        assertEquals("::ffff:1.2.3.4", BuildMachine.normalizedHost("::ffff:1.2.3.4"))
        // Not addresses, so names (as the engine reads them: all-digit labels are DNS labels).
        assertEquals("01.2.3.4", BuildMachine.normalizedHost("01.2.3.4"))
        assertEquals("256.1.1.1", BuildMachine.normalizedHost("256.1.1.1"))
        assertNull(BuildMachine.normalizedHost("[1.2.3.4]"))
        assertNull(BuildMachine.normalizedHost("fe80::1%eth0"))
    }

    @Test fun testValidateNameAndUser() {
        val store = BuildMachineStore(base)
        assertEquals(listOf(BuildMachineIssue.EMPTY_NAME), store.validate(machine(name = "  ")))
        assertEquals(listOf(BuildMachineIssue.BAD_NAME), store.validate(machine(name = "a\u0007b")))
        assertEquals("over 128 bytes", listOf(BuildMachineIssue.BAD_NAME), store.validate(machine(name = "é".repeat(65))))
        assertEquals(listOf(BuildMachineIssue.EMPTY_USER), store.validate(machine(user = "")))
        for (bad in listOf("-me", "me you", "me@host", "mé", "a".repeat(65))) {
            assertEquals(bad, listOf(BuildMachineIssue.BAD_USER), store.validate(machine(user = bad)))
        }
        assertEquals(emptyList<BuildMachineIssue>(), store.validate(machine(user = "build_bot.2-x")))
        assertEquals(setOf(BuildMachineIssue.EMPTY_NAME, BuildMachineIssue.BAD_HOST, BuildMachineIssue.BAD_PORT, BuildMachineIssue.EMPTY_USER,
            BuildMachineIssue.WORK_FOLDER_UNSAFE), store.validate(BuildMachine(UUID.randomUUID(), "", "", 0, "", "/")).toSet())
        assertEquals(listOf("emptyName", "badName", "badHost", "badPort", "emptyUser", "badUser", "workFolderUnsafe"),
            BuildMachineIssue.entries.map { it.wire })
    }

    // File

    @Test fun testMachinesHoldNoSecret() {
        val store = BuildMachineStore(base)
        val saved = machine()
        store.save(saved)
        val file = File(base, BuildMachineStore.FILE_NAME)
        assertEquals("build-machines.json", file.name)
        val json = Json.parseToJsonElement(file.readText()) as JsonArray
        assertEquals(1, json.size)
        val row = json[0].jsonObject
        assertEquals(setOf("id", "name", "host", "port", "user", "workFolder"), row.keys)
        assertEquals("the file's keys are sorted, as iOS writes them", row.keys.sorted(), row.keys.toList())
        assertEquals(saved.id.toString().uppercase(), row["id"]!!.jsonPrimitive.content)
        assertEquals(22, row["port"]!!.jsonPrimitive.int)
        assertEquals("~/senko-builds", row["workFolder"]!!.jsonPrimitive.content)
        // A test result lives in its own file, never beside the machine.
        store.recordTest(saved.id, passed = true)
        val again = Json.parseToJsonElement(file.readText()) as JsonArray
        assertEquals(setOf("id", "name", "host", "port", "user", "workFolder"), again[0].jsonObject.keys)
        assertTrue(File(base, BuildMachineStore.TESTS_FILE_NAME).isFile)
    }

    @Test fun testIosFileShapeLoads() {
        val id = UUID.randomUUID()
        File(base, BuildMachineStore.FILE_NAME).writeText(
            """[{"host":"mac.local","id":"${id.toString().uppercase()}","name":"Mac","port":2222,"user":"me","workFolder":"/b"}]""")
        assertEquals(listOf(BuildMachine(id, "Mac", "mac.local", 2222, "me", "/b")), BuildMachineStore(base).machines.value)
    }

    @Test fun testSaveRefusesInvalidAndReloads() {
        val store = BuildMachineStore(base)
        try {
            store.save(machine(workFolder = "/"))
            fail("an unsafe work folder is refused")
        } catch (refused: BuildMachineStore.Failure.Invalid) {
            assertEquals(listOf(BuildMachineIssue.WORK_FOLDER_UNSAFE), refused.issues)
        }
        assertTrue(store.machines.value.isEmpty())
        var first = machine(name = "B box")
        store.save(first)
        store.save(machine(name = "A box"))
        first = first.copy(name = "B box renamed")
        store.save(first)
        assertEquals("kept in the order added; an edit stays in place", listOf("B box renamed", "A box"), store.machines.value.map { it.name })
        store.recordTest(first.id, passed = false)

        val reopened = BuildMachineStore(base)
        assertEquals(store.machines.value, reopened.machines.value)
        assertEquals(false, reopened.lastTests.value[first.id]?.passed)
        reopened.delete(first.id)
        assertEquals(listOf("A box"), BuildMachineStore(base).machines.value.map { it.name })
        assertNull("a deleted machine's result goes with it", BuildMachineStore(base).lastTests.value[first.id])
    }

    @Test fun testAtMost64() {
        val store = BuildMachineStore(base)
        repeat(BuildMachineStore.MAX_MACHINES) { store.save(machine(name = "M$it")) }
        try {
            store.save(machine(name = "one more"))
            fail("65th")
        } catch (_: BuildMachineStore.Failure.TooMany) {
        }
        assertEquals(64, BuildMachineStore(base).machines.value.size)
    }

    @Test fun testDamagedFileLoadsNothingAndIsNotOverwrittenBlindly() {
        val file = File(base, BuildMachineStore.FILE_NAME)
        file.writeText("not json")
        assertTrue(BuildMachineStore(base).machines.value.isEmpty())
        assertEquals("loading never rewrites the file", "not json", file.readText())
        val good = machine()
        val rows = """[
            {"id":"${good.id}","name":"Mac mini","host":"mac.local","port":22,"user":"me","workFolder":"~/b"},
            {"id":"${UUID.randomUUID()}","name":"Bad","host":"a b","port":22,"user":"me","workFolder":"~/b"},
            {"id":"${UUID.randomUUID()}","name":"Root","host":"h","port":22,"user":"me","workFolder":"/"},
            {"id":"${good.id}","name":"Twin","host":"h","port":22,"user":"me","workFolder":"/x"},
            {"id":"not-a-uuid","name":"Odd","host":"h","port":22,"user":"me","workFolder":"/x"},
            {"id":"${UUID.randomUUID()}","name":"Password","host":"h","port":22,"user":"me","workFolder":"/x","password":"hunter2"}
        ]"""
        file.writeText(rows)
        val loaded = BuildMachineStore(base).machines.value
        assertEquals("entries that break a rule or repeat an id are dropped", listOf("Mac mini", "Password"), loaded.map { it.name })
        assertEquals("a field the store doesn't know is never read or sent", setOf("id", "name", "host", "port", "user", "workFolder"),
            loaded[1].engineForm().keys)
    }

    @Test fun testAddressAndEngineForm() {
        val m = BuildMachine(UUID.fromString("6F1C2D3E-0000-4000-8000-000000000001"), "Mac", "fe80::1", 2222, "me", "~/b")
        assertEquals("me@[fe80::1]:2222", m.address)
        assertEquals("me@mac.local:22", BuildMachine(UUID.randomUUID(), "M", "mac.local", 22, "me", "/b").address)
        assertEquals("me@[fe80::1]:22", BuildMachine(UUID.randomUUID(), "M", "[fe80::1]", 22, "me", "/b").address)
        val form = m.engineForm()
        assertEquals(setOf("id", "name", "host", "port", "user", "workFolder"), form.keys)
        assertEquals("6f1c2d3e-0000-4000-8000-000000000001", form["id"]!!.jsonPrimitive.content)
        assertEquals(2222, form["port"]!!.jsonPrimitive.int)
    }

    @Test fun testMachineDescribesNoAddress() {
        val m = machine(host = "secret-host.example", user = "secret-user")
        assertFalse("a machine's toString names no host or user (it could reach a crash report)",
            m.toString().contains("secret-host") || m.toString().contains("secret-user"))
    }

    // Model (stubbed engine)

    private fun model(engine: StubMachineEngine, store: BuildMachineStore = BuildMachineStore(base), copied: (String) -> Boolean = { true },
                      ensure: () -> CodeDeviceKey.Ensured = { CodeDeviceKey.Ensured.EXISTING }) =
        BuildMachinesModel(store, engine, ensureKey = ensure, comment = "senko-test", copy = copied)

    @Test fun testCopyCopiesOnlyThePublicLine() = runTest {
        val engine = StubMachineEngine()
        val copied = mutableListOf<String>()
        val model = model(engine, copied = { copied.add(it) })
        model.load()
        assertEquals(listOf("prepare", "publicKey senko-test"), engine.calls)
        val key = model.key.value as BuildMachinesModel.KeyState.Ready
        assertEquals(StubMachineEngine.OPENSSH, key.key.openssh)
        assertFalse(key.newKey)
        assertTrue(model.copyKey())
        assertEquals(listOf(StubMachineEngine.OPENSSH), copied)
    }

    @Test fun testCopySaysWhenNothingWasCopied() = runTest {
        val model = model(StubMachineEngine(), copied = { false })
        model.load()
        assertFalse(model.copyKey())
    }

    @Test fun testNewKeyIsAnnounced() = runTest {
        val model = model(StubMachineEngine(), ensure = { CodeDeviceKey.Ensured.REPLACED })
        model.load()
        assertTrue("a key made because the old one couldn't be read says so", (model.key.value as BuildMachinesModel.KeyState.Ready).newKey)
        val first = model(StubMachineEngine(), ensure = { CodeDeviceKey.Ensured.MADE })
        first.load()
        assertFalse("the very first key is no news", (first.key.value as BuildMachinesModel.KeyState.Ready).newKey)
    }

    @Test fun testKeyUnavailableWhenSecureStorageFails() = runTest {
        val engine = StubMachineEngine()
        val model = BuildMachinesModel(BuildMachineStore(base), engine, ensureKey = { throw CodeDeviceKey.Unavailable() },
            comment = "senko-test", copy = { fail("nothing to copy"); false })
        model.load()
        assertEquals(BuildMachinesModel.KeyState.Unavailable, model.key.value)
        assertFalse("no key is asked for when none could be made", engine.calls.any { it.startsWith("publicKey") })
        assertFalse(model.copyKey())
    }

    @Test fun testFirstConnectAsksThenTrustsWhatWasShown() = runTest {
        val store = BuildMachineStore(base)
        val saved = machine(host = "MAC.local")
        store.save(saved)
        val engine = StubMachineEngine()
        val hostKey = BuildMachineHostKey("mac.local", 22, "SHA256:" + "A".repeat(43))
        engine.tests += listOf(BuildMachineCheck.HostKeyUnknown(hostKey), BuildMachineCheck.Connected("Darwin mac 25.0", "/Users/me/senko-builds"))
        val model = model(engine, store)
        model.test(saved.id)
        assertEquals(BuildMachineHostKeyPrompt.Unknown(saved.id, hostKey), model.prompt.value)
        assertEquals("nothing is pinned before the tap", listOf("test ${saved.id}"), engine.calls)
        assertNull("an unanswered host key is no result yet", store.lastTests.value[saved.id])

        model.trust(model.prompt.value!!)
        assertNull(model.prompt.value)
        assertEquals(listOf("test ${saved.id}", "trust mac.local 22 ${hostKey.fingerprint}", "test ${saved.id}"), engine.calls)
        assertEquals(BuildMachineCheck.Connected("Darwin mac 25.0", "/Users/me/senko-builds"), model.checks.value[saved.id])
        assertEquals(true, store.lastTests.value[saved.id]?.passed)
    }

    @Test fun testCancelPinsNothing() = runTest {
        val store = BuildMachineStore(base)
        val saved = machine()
        store.save(saved)
        val engine = StubMachineEngine()
        engine.tests += BuildMachineCheck.HostKeyUnknown(BuildMachineHostKey("mac.local", 22, "SHA256:x"))
        val model = model(engine, store)
        model.test(saved.id)
        val shown = model.prompt.value!!
        model.dismissPrompt()
        model.trust(shown)
        assertEquals("Trust after Cancel does nothing", listOf("test ${saved.id}"), engine.calls)
    }

    @Test fun testChangedKeyNeverOffersTrust() = runTest {
        val store = BuildMachineStore(base)
        val saved = machine()
        store.save(saved)
        val engine = StubMachineEngine()
        engine.tests += BuildMachineCheck.HostKeyChanged("mac.local", 22, "SHA256:old", "SHA256:new")
        val model = model(engine, store)
        model.test(saved.id)
        assertEquals(BuildMachineHostKeyPrompt.Changed(saved.id, "mac.local", 22, "SHA256:old", "SHA256:new"), model.prompt.value)
        assertEquals(false, store.lastTests.value[saved.id]?.passed)
        val changed = model.prompt.value!!
        model.trust(changed)
        assertEquals("Trust is never sent for a changed key", listOf("test ${saved.id}"), engine.calls)

        // Forget saved key is its own action; it doesn't connect or pin anything by itself.
        model.forgetFromPrompt(changed)
        assertNull(model.prompt.value)
        assertEquals(listOf("test ${saved.id}", "forget mac.local 22"), engine.calls)
        assertEquals(BuildMachineNote.KEY_FORGOTTEN, model.notes.value[saved.id])
    }

    /**
     * Final fix wave (I2, ruling 10): Trust pins exactly the prompt that was on screen. A test of another machine that
     * answers in between replaces the prompt; a Trust tap carrying the first prompt then pins nothing, and the new prompt
     * stays for its own sheet. Forget is bound the same way.
     */
    @Test fun testTrustPinsOnlyThePromptOnScreen() = runTest {
        val store = BuildMachineStore(base)
        val a = machine(name = "A", host = "a.local")
        val b = machine(name = "B", host = "b.local")
        store.save(a); store.save(b)
        val engine = StubMachineEngine()
        val keyA = BuildMachineHostKey("a.local", 22, "SHA256:" + "A".repeat(43))
        val keyB = BuildMachineHostKey("b.local", 22, "SHA256:" + "B".repeat(43))
        engine.tests += listOf(BuildMachineCheck.HostKeyUnknown(keyA), BuildMachineCheck.HostKeyUnknown(keyB),
            BuildMachineCheck.Connected("Darwin b", "/w"))
        val model = model(engine, store)
        model.test(a.id)
        val shownA = model.prompt.value!!
        model.test(b.id)
        val shownB = model.prompt.value!!
        assertEquals(BuildMachineHostKeyPrompt.Unknown(b.id, keyB), shownB)

        model.trust(shownA)
        assertEquals("A's key was never pinned: it isn't the prompt now", listOf("test ${a.id}", "test ${b.id}"), engine.calls)
        assertEquals("B's question stays for its sheet", shownB, model.prompt.value)

        model.trust(shownB)
        assertEquals(listOf("test ${a.id}", "test ${b.id}", "trust b.local 22 ${keyB.fingerprint}", "test ${b.id}"), engine.calls)

        // Forget: only for the changed-key prompt still on screen.
        engine.tests += listOf(BuildMachineCheck.HostKeyChanged("a.local", 22, "SHA256:old", "SHA256:new"),
            BuildMachineCheck.HostKeyChanged("b.local", 22, "SHA256:old", "SHA256:new"))
        model.test(a.id)
        val changedA = model.prompt.value!!
        model.test(b.id)
        model.forgetFromPrompt(changedA)
        assertFalse("A's pin isn't forgotten from B's sheet", engine.calls.any { it.startsWith("forget") })
    }

    @Test fun testChangedAddressDropsTheStoredResult() {
        val store = BuildMachineStore(base)
        val saved = machine()
        store.save(saved)
        store.recordTest(saved.id, true)
        store.save(saved.copy(name = "Renamed"))
        assertEquals("a new name keeps the stored result", true, store.lastTests.value[saved.id]?.passed)
        store.save(saved.copy(host = "other.local"))
        assertNull("another address was never tested: no stored Connected", store.lastTests.value[saved.id])
        assertNull("and it stays gone after a reload", BuildMachineStore(base).lastTests.value[saved.id])
    }

    @Test fun testFailuresAreRecorded() = runTest {
        val store = BuildMachineStore(base)
        val saved = machine()
        store.save(saved)
        val engine = StubMachineEngine()
        engine.tests += BuildMachineCheck.Failed(BuildMachineProblem.AUTH)
        val model = model(engine, store)
        model.test(saved.id)
        assertEquals(BuildMachineCheck.Failed(BuildMachineProblem.AUTH), model.checks.value[saved.id])
        assertEquals(false, store.lastTests.value[saved.id]?.passed)
        assertNull(model.prompt.value)
    }

    @Test fun testDeleteForgetsTheKeyOnlyWhenNoOtherMachineUsesIt() = runTest {
        val store = BuildMachineStore(base)
        val a = machine(name = "A")
        val b = machine(name = "B", host = "MAC.LOCAL.")
        val c = machine(name = "C", host = "other.local")
        for (m in listOf(a, b, c)) store.save(m)
        val engine = StubMachineEngine()
        val model = model(engine, store)
        model.delete(a.id)
        assertEquals("B still uses mac.local:22", emptyList<String>(), engine.calls)
        model.delete(b.id)
        assertEquals(listOf("forget mac.local 22"), engine.calls)
        assertEquals(listOf("C"), store.machines.value.map { it.name })
    }

    /**
     * Fix round 1: the screen leaves the machine's page as soon as Delete is confirmed, which cancels whatever the page
     * started. The model's actions run to the end on their own regardless: the entry goes and its pinned key is forgotten.
     */
    @Test fun testActionsFinishWhenTheirCallerGoesAway() = kotlinx.coroutines.runBlocking {
        val store = BuildMachineStore(base)
        val saved = machine()
        store.save(saved)
        val engine = StubMachineEngine().apply { delayMillis = 300 }
        val model = model(engine, store)
        val caller = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Default).launch { model.delete(saved.id) }
        kotlinx.coroutines.delay(50)
        caller.cancel()
        kotlinx.coroutines.withTimeout(5_000) { while ("forget mac.local 22" !in engine.calls) kotlinx.coroutines.delay(20) }
        assertTrue("the entry is gone", store.machines.value.isEmpty())
        assertEquals(listOf("forget mac.local 22"), engine.calls)

        // The same for a test and a trust whose page closed meanwhile: the result is still recorded.
        val other = machine(name = "Other", host = "other.local")
        store.save(other)
        engine.tests += BuildMachineCheck.Connected("Darwin", "/w")
        val testing = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Default).launch { model.test(other.id) }
        kotlinx.coroutines.delay(50)
        testing.cancel()
        kotlinx.coroutines.withTimeout(5_000) { while (store.lastTests.value[other.id] == null) kotlinx.coroutines.delay(20) }
        assertEquals(true, store.lastTests.value[other.id]?.passed)
    }

    @Test fun testDeleteSaysWhetherItDeleted() = runTest {
        val store = BuildMachineStore(base)
        val saved = machine()
        store.save(saved)
        val model = model(StubMachineEngine(), store)
        assertTrue(model.delete(saved.id))
        assertFalse("nothing to delete", model.delete(saved.id))
        // A folder the file can't be written to: refused, the machine stays, its key is not forgotten.
        val blocked = File(base, "blocked")
        val stuck = BuildMachineStore(blocked)
        val kept = machine()
        stuck.save(kept)
        val engine = StubMachineEngine()
        blocked.setWritable(false)
        try {
            // Root (the CI container) writes through folder permissions, so the refusal can't be staged there.
            if (blocked.canWrite()) return@runTest
            assertFalse(model(engine, stuck).delete(kept.id))
            assertEquals(listOf(kept), stuck.machines.value)
            assertTrue("a machine that stays keeps its key", engine.calls.isEmpty())
        } finally {
            blocked.setWritable(true)
        }
    }

    @Test fun testSaveDropsAResultForAnotherAddress() = runTest {
        val store = BuildMachineStore(base)
        val saved = machine()
        store.save(saved)
        val engine = StubMachineEngine()
        engine.tests += BuildMachineCheck.Failed(BuildMachineProblem.NETWORK)
        val model = model(engine, store)
        model.test(saved.id)
        model.save(saved.copy(name = "Renamed"))
        assertEquals("a new name keeps the result", BuildMachineCheck.Failed(BuildMachineProblem.NETWORK), model.checks.value[saved.id])
        model.save(saved.copy(host = "other.local"))
        assertNull("another address is another machine to test", model.checks.value[saved.id])
    }

    // Decoding

    /** The SSH answers' codes: decoded for git and SSH answers only, never by the shared decoder. */
    @Test fun testSSHCodesDecodeOnlyForSSHAnswers() {
        fun refusal(code: String, detail: String? = null) = CodeNative.BridgeException(CodeNative.INVALID, code, "m", 0, detail)
        assertEquals(CodeFailure.Git(CodeGitError("notConfigured")), (CodeFailure.fromGit(refusal("notConfigured")) as CodeFailureException).failure)
        for (code in listOf("notConfigured", "hostKeyUnknown", "hostKeyChanged", "notMirror")) {
            assertTrue("the shared decoder leaves $code alone", CodeFailure.from(refusal(code)) is CodeNative.BridgeException)
        }
        assertEquals(CodeFailure.HostKeyUnknown, (CodeFailure.fromGit(refusal("hostKeyUnknown")) as CodeFailureException).failure)
        assertEquals(CodeFailure.HostKeyChanged, (CodeFailure.fromGit(refusal("hostKeyChanged")) as CodeFailureException).failure)
        assertEquals(CodeFailure.NotMirror, (CodeFailure.fromGit(refusal("notMirror")) as CodeFailureException).failure)
        assertEquals(CodeFailure.Git(CodeGitError("notConfigured")), CodeFailure.job(CodeJobFailureBody("notConfigured")))
        assertEquals(BuildMachineCheck.Failed(BuildMachineProblem.NOT_CONFIGURED), BuildMachineCheck.of("notConfigured", null))

        val changed = """{"failure":"hostKeyChanged","message":"m","detail":{"host":"h","port":22,"expected":"SHA256:a","actual":"SHA256:b"}}"""
        assertEquals(BuildMachineCheck.HostKeyChanged("h", 22, "SHA256:a", "SHA256:b"), BuildMachineCheck.job(1, changed))
        val unknown = """{"failure":"hostKeyUnknown","message":"m","detail":{"host":"h","port":2222,"fingerprint":"SHA256:c"}}"""
        assertEquals(BuildMachineCheck.HostKeyUnknown(BuildMachineHostKey("h", 2222, "SHA256:c")), BuildMachineCheck.job(1, unknown))
        assertEquals(BuildMachineCheck.Connected("Darwin x", "/w"), BuildMachineCheck.job(0, """{"uname":"Darwin x","workFolder":"/w"}"""))
        assertEquals(BuildMachineCheck.Failed(BuildMachineProblem.AUTH), BuildMachineCheck.job(1, """{"failure":"auth","message":"m"}"""))
        assertEquals(BuildMachineCheck.Failed(BuildMachineProblem.IO), BuildMachineCheck.job(5, """{"failure":"io","message":"m"}"""))
        assertEquals("a host-key answer without its detail can't be trusted from", BuildMachineCheck.Failed(BuildMachineProblem.OTHER),
            BuildMachineCheck.job(1, """{"failure":"hostKeyUnknown","message":"m"}"""))
        assertEquals(BuildMachineCheck.Failed(BuildMachineProblem.OTHER), BuildMachineCheck.job(1, null))
        assertEquals(BuildMachineCheck.Failed(BuildMachineProblem.OTHER), BuildMachineCheck.job(1, """{"failure":"somethingNew"}"""))
        // A call's refusal: the same codes from the bridge's body.
        assertEquals(BuildMachineCheck.HostKeyUnknown(BuildMachineHostKey("h", 1, "SHA256:d")),
            BuildMachineCheck.of("hostKeyUnknown", """{"host":"h","port":1,"fingerprint":"SHA256:d"}"""))
    }
}

/** The SSH engine stand-in: records every call (no secret ever reaches it) and answers [tests] in order. */
class StubMachineEngine : BuildMachineEngine {
    companion object {
        const val OPENSSH = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINdamAGCsQq31Uv+08lkBzoO4XLz2qYjJa8CGmj3B1Ea senko-test"
    }

    private val recorded = Collections.synchronizedList(mutableListOf<String>())
    val tests: MutableList<BuildMachineCheck> = Collections.synchronizedList(mutableListOf())
    val calls: List<String> get() = synchronized(recorded) { recorded.toList() }
    /** A slow machine: forget and test wait this long first. */
    @Volatile var delayMillis = 0L

    override suspend fun prepare(): Boolean { recorded += "prepare"; return true }

    override suspend fun publicKey(comment: String): BuildMachinePublicKey {
        recorded += "publicKey $comment"
        return BuildMachinePublicKey(OPENSSH, "SHA256:device")
    }

    override suspend fun test(machine: BuildMachine): BuildMachineCheck {
        recorded += "test ${machine.id}"
        if (delayMillis > 0) kotlinx.coroutines.delay(delayMillis)
        return synchronized(tests) { if (tests.isEmpty()) BuildMachineCheck.Failed(BuildMachineProblem.NETWORK) else tests.removeAt(0) }
    }

    override suspend fun trust(key: BuildMachineHostKey) { recorded += "trust ${key.host} ${key.port} ${key.fingerprint}" }

    override suspend fun forget(host: String, port: Int) {
        if (delayMillis > 0) kotlinx.coroutines.delay(delayMillis)
        recorded += "forget $host $port"
    }
}

