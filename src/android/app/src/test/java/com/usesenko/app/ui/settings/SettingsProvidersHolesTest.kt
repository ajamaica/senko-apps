package com.usesenko.app.ui.settings

import com.usesenko.app.R
import com.usesenko.app.config.ConfigRisk
import com.usesenko.app.config.ConfigValue
import com.usesenko.app.config.confirm.ConfigConfirmationGate
import com.usesenko.app.config.confirm.ConfirmOutcome
import com.usesenko.app.config.confirm.PendingConfigChange
import com.usesenko.app.config.confirm.PendingConfigChangeItem
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Contract for the provider settings holes described in
 * docs/cleanroom/android/settings-providers-holes.md.
 *
 * Tests named `holeN_...` call code that lives inside hole N. Tests named
 * `contract_...` pin the state owners the composable holes call into: the
 * rules a fill must not replace with its own.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SettingsProvidersHolesTest {

    // File-private declarations whose names the code that remains still calls.

    private fun setupFile() = Class.forName("com.usesenko.app.ui.settings.AddProviderScreenKt")
    private fun detailFile() = Class.forName("com.usesenko.app.ui.settings.ProviderDetailScreenKt")

    private fun textOf(owner: Class<*>, name: String, argument: Any, type: Class<*>): String =
        owner.getDeclaredMethod(name, type).apply { isAccessible = true }.invoke(null, argument) as String

    private fun keyBase(type: ProviderType) = textOf(setupFile(), "apiKeyDefaultBaseUrl", type, ProviderType::class.java)
    private fun tokenBase(type: ProviderType) = textOf(setupFile(), "manualTokenDefaultBaseUrl", type, ProviderType::class.java)
    private fun detailMask(key: String) = textOf(detailFile(), "maskedKey", key, String::class.java)
    private fun logged(url: String) = textOf(detailFile(), "loggableBaseUrl", url, String::class.java)

    // Hole 1: the services offered in step 1

    @Test fun hole1_servicesAreOfferedInThisOrder() {
        val field = setupFile().getDeclaredField("providerDisplayOrder").apply { isAccessible = true }
        assertEquals(
            listOf(
                ProviderType.openAI, ProviderType.anthropic, ProviderType.gemini,
                ProviderType.xAI, ProviderType.kimiCode, ProviderType.openRouter,
            ),
            field.get(null),
        )
    }

    // Holes 4 and 5: the endpoint field's placeholder

    @Test fun hole4_keyPathPlaceholderForEveryType() {
        val expected = mapOf(
            ProviderType.gemini to "https://generativelanguage.googleapis.com/v1beta",
            ProviderType.anthropic to "https://api.anthropic.com",
            ProviderType.openAI to "https://api.openai.com",
        )
        for (type in ProviderType.entries) {
            assertEquals(type.name, expected[type] ?: "https://api.example.com", keyBase(type))
        }
    }

    @Test fun hole5_tokenPathPlaceholderForEveryType() {
        val expected = mapOf(
            ProviderType.gemini to "https://generativelanguage.googleapis.com/v1beta",
            ProviderType.anthropic to "https://api.anthropic.com",
            ProviderType.openAI to "https://api.openai.com",
            ProviderType.openAIResponses to "https://api.openai.com",
            ProviderType.openRouter to "https://openrouter.ai/api/v1",
            ProviderType.xAI to "https://api.x.ai/v1",
            ProviderType.kimiCode to "https://api.kimi.com/coding/v1",
        )
        for (type in ProviderType.entries) {
            assertEquals(type.name, expected[type] ?: "", tokenBase(type))
        }
    }

    // Hole 7: the signed-in token shown on the setup form

    @Test fun hole7_shortTokensShowOnlyStars() {
        assertEquals("", maskOAuthToken(""))
        assertEquals("*", maskOAuthToken("a"))
        assertEquals("****", maskOAuthToken("abcd"))
    }

    @Test fun hole7_longerTokensShowAThirdOfEachEndUpToTen() {
        assertEquals("a**********e", maskOAuthToken("abcde"))
        assertEquals("ab**********ef", maskOAuthToken("abcdef"))
        assertEquals("abcd**********ijkl", maskOAuthToken("abcdefghijkl"))
        val thirty = "abcdefghijklmnopqrstuvwxyz0123"
        assertEquals("abcdefghij**********uvwxyz0123", maskOAuthToken(thirty))
        val long = "0123456789".repeat(10)
        assertEquals("0123456789**********0123456789", maskOAuthToken(long))
    }

    @Test fun hole7_theMiddleNeverShows() {
        val token = "HEAD-0123-SECRETMIDDLEPART-4567-TAIL"
        assertFalse(maskOAuthToken(token).contains("SECRETMIDDLEPART"))
    }

    // Hole 9: what the endpoint save may write to the log (deliberate difference)

    private fun assertNoneOf(result: String, vararg secrets: String) {
        for (secret in secrets) assertFalse("'$result' must not contain '$secret'", result.contains(secret))
    }

    @Test fun hole9_aBlankAddressIsLoggedAsDefault() {
        assertEquals("default", logged(""))
        assertEquals("default", logged("   "))
        assertEquals("default", logged(" \n\t "))
    }

    @Test fun hole9_onlySchemeAndHostOfAnAddressAreLogged() {
        val plain = logged("https://api.stub.invalid/v1/chat/secret-path")
        assertEquals("https://api.stub.invalid", plain)
        assertNoneOf(plain, "secret-path", "/v1")

        val userInfo = logged("https://stub-user:stub-password@api.stub.invalid/v1")
        assertEquals("https://api.stub.invalid", userInfo)
        assertNoneOf(userInfo, "stub-user", "stub-password", "@")

        val query = logged("https://api.stub.invalid/openai?api-version=1&key=test-key-1234567890#frag-secret")
        assertEquals("https://api.stub.invalid", query)
        assertNoneOf(query, "test-key-1234567890", "api-version", "?", "frag-secret")

        val port = logged("http://10.0.2.2:9/v1")
        assertEquals("http://10.0.2.2", port)
        assertNoneOf(port, ":9", "/v1")

        assertEquals("https://api.stub.invalid", logged("  https://api.stub.invalid/v1?key=test-key \n"))
    }

    @Test fun hole9_anIpv6HostKeepsItsBracketsAndLosesItsPort() {
        val result = logged("http://stub-user:stub-password@[2001:db8::1]:8443/v1?key=test-key")
        assertEquals("http://[2001:db8::1]", result)
        assertNoneOf(result, "8443", "stub-password", "test-key", "/v1")
    }

    @Test fun hole9_upperCaseSchemeAndHostComeBackAsTyped() {
        val result = logged("HTTPS://API.Stub.INVALID/Path?Key=TEST-KEY")
        assertEquals("HTTPS://API.Stub.INVALID", result)
        assertNoneOf(result, "Path", "TEST-KEY")
    }

    @Test fun hole9_textWithoutASchemeOrAHostIsUnparseable() {
        val cases = listOf(
            "api.stub.invalid/v1?key=test-key-1234567890",
            "//api.stub.invalid/v1?key=test-key-1234567890",
            "localhost:9/v1/test-key-1234567890",
            "https:///v1/test-key-1234567890",
            "https://?key=test-key-1234567890",
            "https://test-key-1234567890@",
            "mailto:test-key-1234567890@stub.invalid",
            "test-key-1234567890",
            "https://bad_host.invalid/test-key-1234567890",
        )
        for (text in cases) assertEquals(text, "unparseable", logged(text))
    }

    @Test fun hole9_textWithALineBreakOrSpaceInsideIsUnparseable() {
        val cases = listOf(
            "https://api.stub.invalid/v1\n?key=test-key-1234567890",
            "https://api.stub.invalid\nAuthorization: Bearer test-key-1234567890",
            "https://api.stub.invalid/v1 test-key-1234567890",
            "https://api.stub.invalid/%zz?key=test-key-1234567890",
        )
        for (text in cases) {
            val result = logged(text)
            assertEquals(text, "unparseable", result)
            assertNoneOf(result, "test-key-1234567890", "\n")
        }
    }

    // Hole 12: the stored key or token shown on the provider page

    @Test fun hole12_keysUpToTenCharactersBecomeOneDotEach() {
        assertEquals("", detailMask(""))
        assertEquals("•", detailMask("a"))
        assertEquals("••••••••••", detailMask("1234567890"))
    }

    @Test fun hole12_longerKeysShowSixAndFour() {
        assertEquals("123456...8901", detailMask("12345678901"))
        assertEquals("test-k...7890", detailMask("test-key-1234567890"))
    }

    @Test fun hole12_aLineBreakInAShortKeyIsNotReplaced() {
        assertEquals("••\n••", detailMask("ab\ncd"))
    }

    // Review Focus 1: what makes the setup form's Save available, and what it writes

    private class Recorder {
        val saved = mutableListOf<ProviderSetupDraft.Save>()
        val discarded = mutableListOf<String>()
        var logins = 0
        var login: suspend (String, (String, String) -> Unit) -> String? = { _, _ -> null }
        val effects = ProviderSetupSession.Effects(
            login = { id, show -> logins++; login(id, show) },
            discard = { discarded += it },
            save = { saved += it },
        )
    }

    private fun keyDraft(type: ProviderType = ProviderType.openAI, name: String = "Stub", key: String = "", endpoint: String = "") =
        ProviderSetupDraft(type, ProviderCredential.apiKey, name, key = key, endpoint = endpoint)

    @Test fun contract_anEmptyOrBlankKeyCannotBeSavedWithoutAnEndpoint() = runTest {
        val recorder = Recorder()
        val session = ProviderSetupSession(backgroundScope, recorder.effects)
        assertFalse(session.canSave(keyDraft()))
        assertFalse(session.canSave(keyDraft(key = "  \n\t ")))
        assertNull(session.save(keyDraft(key = "   ")))
        assertTrue(recorder.saved.isEmpty())
    }

    @Test fun contract_onlyTwoProtocolsMaySaveAnEndpointWithoutAKey() = runTest {
        val session = ProviderSetupSession(backgroundScope, Recorder().effects)
        val keyless = setOf(ProviderType.openAI, ProviderType.anthropic)
        for (type in ProviderType.entries) {
            assertEquals(type.name, type in keyless, session.canSave(keyDraft(type, endpoint = "http://10.0.2.2:9")))
            assertFalse(type.name, session.canSave(keyDraft(type, endpoint = "   ")))
        }
    }

    @Test fun contract_pastedSpacesAndLineBreaksAreCutFromTheEndsOnly() = runTest {
        val recorder = Recorder()
        val session = ProviderSetupSession(backgroundScope, recorder.effects)
        val draft = keyDraft(name = "  Stub one  ", key = "\n  test key\twith gap \r\n", endpoint = "  http://10.0.2.2:9/v1 \n")
        val instance = session.save(draft)!!
        val plan = recorder.saved.single()
        assertEquals("test key\twith gap", plan.key)
        assertEquals("http://10.0.2.2:9/v1", instance.customBaseURL)
        assertEquals("  Stub one  ", instance.label)
        assertEquals(instance, plan.instance)
    }

    @Test fun contract_aBlankNameFallsBackToTheTypeNameAndLongValuesAreKeptWhole() = runTest {
        val recorder = Recorder()
        val session = ProviderSetupSession(backgroundScope, recorder.effects)
        val long = "k".repeat(5000)
        val instance = session.save(keyDraft(name = "   ", key = long, endpoint = "e".repeat(3000)))!!
        assertEquals(ProviderType.openAI.displayName, instance.label)
        assertEquals(long, recorder.saved.single().key)
        assertEquals(3000, instance.customBaseURL!!.length)
        val named = ProviderSetupSession(backgroundScope, Recorder().effects).save(keyDraft(name = "n".repeat(4000), key = "test-key"))!!
        assertEquals(4000, named.label.length)
    }

    @Test fun contract_aDuplicateNameIsSuggestedAwayButNotRefused() = runTest {
        fun existing(label: String) = ProviderInstance(label, label, ProviderType.openAI, ProviderCredential.apiKey)
        assertEquals("OpenAI", ProviderSetupDraft.suggestedName("OpenAI", emptyList()))
        assertEquals("OpenAI 2", ProviderSetupDraft.suggestedName("OpenAI", listOf(existing("OpenAI"))))
        assertEquals("OpenAI 3", ProviderSetupDraft.suggestedName("OpenAI", listOf(existing("OpenAI"), existing("OpenAI 2"))))
        assertEquals("OpenAI", ProviderSetupDraft.suggestedName("OpenAI", listOf(existing("openai"), existing("OpenAI 2"))))
        val recorder = Recorder()
        val session = ProviderSetupSession(backgroundScope, recorder.effects)
        assertTrue(session.canSave(keyDraft(name = "OpenAI", key = "test-key")))
        assertEquals("OpenAI", session.save(keyDraft(name = "OpenAI", key = "test-key"))!!.label)
    }

    @Test fun contract_nothingIsWrittenUntilSaveAndASecondTapWritesNothing() = runTest {
        val recorder = Recorder()
        val session = ProviderSetupSession(backgroundScope, recorder.effects)
        val draft = keyDraft(key = "test-key")
        repeat(3) { assertTrue(session.canSave(draft)) }
        assertTrue(recorder.saved.isEmpty())
        assertTrue(recorder.discarded.isEmpty())
        val id = session.pendingID
        val first = session.save(draft)
        assertEquals(id, first?.id)
        assertEquals(1, recorder.saved.size)
        assertFalse(session.canSave(draft))
        assertNull(session.save(draft))
        assertEquals(1, recorder.saved.size)
        session.dispose()
        assertTrue("a saved provider's credential is never discarded", recorder.discarded.isEmpty())
    }

    @Test fun contract_theResponsesChoiceAndVersionSuffixFollowTheDraft() = runTest {
        val chat = ProviderSetupSession(backgroundScope, Recorder().effects)
            .save(keyDraft(key = "test-key").copy(responses = true, appendVersion = false))!!
        assertTrue(chat.useResponsesAPI)
        assertFalse(chat.appendV1Suffix)
        val other = ProviderSetupSession(backgroundScope, Recorder().effects)
            .save(keyDraft(ProviderType.anthropic, key = "test-key").copy(responses = true))!!
        assertFalse(other.useResponsesAPI)
        assertTrue(other.appendV1Suffix)
    }

    @Test fun contract_aManualTokenIsRequiredOnTheSignInPathUntilSignedIn() = runTest {
        val recorder = Recorder()
        val session = ProviderSetupSession(backgroundScope, recorder.effects)
        val draft = ProviderSetupDraft(ProviderType.anthropic, ProviderCredential.oauth, "Stub")
        assertFalse(session.canSave(draft))
        assertFalse(session.canSave(draft.copy(bearer = " \n ")))
        val instance = session.save(draft.copy(bearer = "  test token \n", endpoint = " http://10.0.2.2:9 "))!!
        assertEquals("test token", recorder.saved.single().key)
        assertEquals(ProviderCredential.oauth, instance.credentialType)
        assertEquals("http://10.0.2.2:9", instance.customBaseURL)
    }

    @Test fun contract_leavingAnUnsavedFormDiscardsItsPendingCredentialOnce() = runTest {
        val recorder = Recorder()
        val session = ProviderSetupSession(backgroundScope, recorder.effects)
        val id = session.pendingID
        session.dispose()
        session.dispose()
        assertEquals(listOf(id), recorder.discarded)
        assertFalse(session.canSave(keyDraft(key = "test-key")))
        assertNull(session.save(keyDraft(key = "test-key")))
        assertTrue(recorder.saved.isEmpty())
    }

    // The device-login dialog's owner: states, the wait, and Cancel

    @Test fun contract_theDeviceCodeShowsWhileWaitingAndCancelStopsTheWait() = runTest {
        val recorder = Recorder()
        val started = CompletableDeferred<Unit>()
        val stopped = CompletableDeferred<Unit>()
        recorder.login = { _, show ->
            show("ABCD-1234", "https://example.invalid/device")
            started.complete(Unit)
            try { awaitCancellation() } catch (cancelled: CancellationException) { stopped.complete(Unit); throw cancelled }
        }
        val session = ProviderSetupSession(backgroundScope, recorder.effects)
        val first = session.pendingID
        assertNull(session.credentials.state.value.deviceCode)
        session.signIn()
        runCurrent()
        assertTrue("the sign-in must have started", started.isCompleted)
        val waiting = session.credentials.state.value
        assertTrue(waiting.busy)
        assertEquals(ProviderCredentialSession.DeviceCode("ABCD-1234", "https://example.invalid/device"), waiting.deviceCode)
        assertFalse("Save is off while a sign-in runs", session.canSave(keyDraft(key = "test-key")))

        session.signIn()
        runCurrent()
        assertEquals("a second tap while busy starts nothing", 1, recorder.logins)

        session.cancelSignIn()
        runCurrent()
        assertTrue("the wait must have been cancelled", stopped.isCompleted)
        val after = session.credentials.state.value
        assertFalse(after.busy)
        assertNull(after.deviceCode)
        assertNull(after.error)
        assertEquals("", after.token)
        assertNotEquals(first, session.pendingID)
        assertTrue(first in recorder.discarded)
        assertTrue(recorder.saved.isEmpty())
    }

    @Test fun contract_aFailedSignInShowsItsMessageAndASuccessShowsTheToken() = runTest {
        val recorder = Recorder()
        recorder.login = { _, _ -> throw IllegalStateException("stub refused") }
        val session = ProviderSetupSession(backgroundScope, recorder.effects)
        session.signIn()
        runCurrent()
        assertEquals("stub refused", session.credentials.state.value.error)
        assertFalse(session.credentials.state.value.busy)
        assertEquals(1, recorder.discarded.size)

        recorder.login = { _, _ -> "made-up-token-0123456789" }
        session.signIn()
        runCurrent()
        val state = session.credentials.state.value
        assertEquals("made-up-token-0123456789", state.token)
        assertNull(state.error)
        assertFalse(state.busy)
        val oauth = ProviderSetupDraft(ProviderType.anthropic, ProviderCredential.oauth, "Stub")
        assertTrue(session.canSave(oauth))
        val instance = session.save(oauth)!!
        assertNull("a signed-in save stores no key of its own", recorder.saved.single().key)
        assertNull(instance.customBaseURL)
    }

    // The provider page: what Save URL settings and Save token write

    @Test fun contract_endpointSaveTrimsTheTextAndClearsBlankFields() {
        val source = ProviderInstance("p", "Stub", ProviderType.openAI, ProviderCredential.apiKey,
            customBaseURL = "http://old.invalid", customUserAgent = "Old/1")
        // Stored without the white space at its ends, as the setup form stores the same field.
        val typed = ProviderDetailSetting.Endpoint(" http://10.0.2.2:9/v1 ", false, " Agent/2 \n").applyingTo(source)
        assertEquals("http://10.0.2.2:9/v1", typed.customBaseURL)
        assertEquals("Agent/2", typed.customUserAgent)
        assertFalse(typed.appendV1Suffix)
        val cleared = ProviderDetailSetting.Endpoint("  ", true, "\n").applyingTo(source)
        assertNull(cleared.customBaseURL)
        assertNull(cleared.customUserAgent)
        assertTrue(cleared.appendV1Suffix)
    }

    @Test fun contract_endpointSaveWritesOnlyWhenSomethingChangedAndOnlyToALiveProvider() {
        val source = ProviderInstance("p", "Stub", ProviderType.openAI, ProviderCredential.apiKey, customBaseURL = "http://10.0.2.2:9")
        val writes = mutableListOf<ProviderInstance>()
        val same = ProviderDetailSetting.Endpoint("http://10.0.2.2:9", source.appendV1Suffix, "")
        same.commit("p", { source }, { writes += it })
        same.commit("gone", { null }, { writes += it })
        assertTrue(writes.isEmpty())
        ProviderDetailSetting.Endpoint("http://10.0.2.2:10", source.appendV1Suffix, "").commit("p", { source }, { writes += it })
        assertEquals("http://10.0.2.2:10", writes.single().customBaseURL)
    }

    @Test fun fix4_aCommitSaysWhetherItWroteSoAnUnchangedSaveIsNotLogged() {
        val source = ProviderInstance("p", "Stub", ProviderType.openAI, ProviderCredential.apiKey, customBaseURL = "http://10.0.2.2:9")
        assertFalse(ProviderDetailSetting.Endpoint(" http://10.0.2.2:9 ", source.appendV1Suffix, "").commit("p", { source }, {}))
        assertFalse(ProviderDetailSetting.Endpoint("http://10.0.2.2:10", source.appendV1Suffix, "").commit("gone", { null }, {}))
        assertTrue(ProviderDetailSetting.Endpoint("http://10.0.2.2:10", source.appendV1Suffix, "").commit("p", { source }, {}))
    }

    @Test fun fix3_anAddressThatIsNotAWebAddressIsRefusedWithAMessage() {
        assertNull(endpointUrlProblem(""))
        assertNull(endpointUrlProblem("  \n"))
        assertNull(endpointUrlProblem(" https://10.0.2.2:9/v1 "))
        assertNull(endpointUrlProblem("HTTP://[::1]:8080"))
        // Shapes that work today and must stay accepted (review I4).
        assertNull(endpointUrlProblem("http://llama_server:8080/v1"))
        assertNull(endpointUrlProblem("https://host.invalid/openai/deployments/{name}"))
        assertNull(endpointUrlProblem("https://host.invalid/v1?a=b|c^d"))
        assertNull(endpointUrlProblem("https://host.invalid/a path/v1"))
        assertNull(endpointUrlProblem("https://user:key@host.invalid/v1"))
        assertNull(endpointUrlProblem("https://host.invalid/v1?x=1"))
        assertNull(endpointUrlProblem("  https://host.invalid/v1  "))
        val invalid = R.string.provider_detail_url_invalid
        assertEquals(invalid, endpointUrlProblem("10.0.2.2:9/v1"))
        assertEquals(invalid, endpointUrlProblem("ftp://10.0.2.2"))
        assertEquals(invalid, endpointUrlProblem("https://"))
        assertEquals(invalid, endpointUrlProblem("ws://10.0.2.2"))
        assertEquals(invalid, endpointUrlProblem("file:///etc/hosts"))
    }

    @Test fun contract_aPastedManualTokenLosesAllWhiteSpace() {
        assertEquals("testtoken123", ProviderDetailSetting.manualToken("  test\ttoken\r\n 123 \n"))
        assertEquals("", ProviderDetailSetting.manualToken(" \n\t "))
    }

    // The configuration confirmation: what Apply and Cancel hand back

    private fun item(name: String, risk: ConfigRisk = ConfigRisk.NORMAL) = PendingConfigChangeItem(
        displayName = name, path = "providers.$name", oldDisplay = "1", newDisplay = "2", verb = "set", risk = risk,
    )

    @Test fun contract_applyHandsBackEveryRowWithItsSwitchAndCancelRejects() {
        val dispatcher = StandardTestDispatcher()
        Dispatchers.setMain(dispatcher)
        try {
            runTest(dispatcher) {
                val change = PendingConfigChange(items = listOf(item("a"), item("b", ConfigRisk.DESTRUCTIVE)), caption = "why")
                val asked = async { ConfigConfirmationGate.requestConfirmation(change) }
                runCurrent()
                assertEquals(change, ConfigConfirmationGate.pending.value)
                val answered = listOf(change.items[0], change.items[1].copy(isApproved = false))
                ConfigConfirmationGate.userApprove(answered)
                runCurrent()
                assertEquals(ConfirmOutcome.Approved(answered), asked.await())
                assertNull(ConfigConfirmationGate.pending.value)

                val second = PendingConfigChange(items = listOf(item("c")), caption = null)
                val askedAgain = async { ConfigConfirmationGate.requestConfirmation(second) }
                runCurrent()
                ConfigConfirmationGate.userReject()
                ConfigConfirmationGate.userReject()
                runCurrent()
                assertEquals(ConfirmOutcome.Rejected, askedAgain.await())
                assertNull(ConfigConfirmationGate.pending.value)
            }
        } finally {
            ConfigConfirmationGate.userReject()
            Dispatchers.resetMain()
        }
    }

    // The audit page's Revert: one confirmation, one call

    @Test fun contract_confirmingARevertTwiceCallsTheBridgeOnce() = runTest {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        try {
            val gate = CompletableDeferred<AuditRevertOutcome>()
            val calls = mutableListOf<String>()
            val state = AuditRevertState { id -> calls += id; gate.await() }
            assertTrue(state.pending.isEmpty())
            val job = state.confirm("entry")!!
            assertNull(state.confirm("entry"))
            runCurrent()
            assertEquals(listOf("entry"), calls)
            assertEquals(setOf("entry"), state.pending)
            assertNull(state.result)
            gate.complete(AuditRevertOutcome(true))
            runCurrent()
            job.join()
            assertTrue(state.pending.isEmpty())
            assertEquals("entry", state.result?.entryID)
            state.acknowledge()
            assertNull(state.result)
        } finally { Dispatchers.resetMain() }
    }

    // Kept bug 20, fixed: a history value that is a URL is shown without what may be a secret in it

    @Test fun bug20_aStoredUrlIsShownWithoutUserInfoAndWithMaskedQueryValues() {
        // As an existing history file holds it: unredacted, with the platform's escaped slashes.
        val stored = "\"https:\\/\\/made-up-user:made-up-pass@api.stub.invalid\\/v1?key=test-key-1234567890&api-version=1\""
        val shown = auditDisplayJSON(stored)
        assertEquals("\u2022\u2022\u2022@api.stub.invalid/v1?key=\u2022\u2022\u2022&api-version=\u2022\u2022\u2022".let { "https://$it" }, shown)
        assertNoneOf(shown, "test-key-1234567890", "made-up-user", "made-up-pass")
        // A URL without anything to hide, and text that is not a URL, are shown as before.
        assertEquals("https://api.stub.invalid/v1", auditDisplayJSON("\"https:\\/\\/api.stub.invalid\\/v1\""))
        // A URL among other words is redacted as well.
        assertEquals("see https://\u2022\u2022\u2022@api.stub.invalid", auditDisplayJSON("\"see https://u:p@api.stub.invalid\""))
        assertEquals("Made-Up-Agent/1 key=test-key-1234567890", auditDisplayJSON("\"Made-Up-Agent/1 key=test-key-1234567890\""))
    }

    @Test fun bug20_aUrlInsideAStoredObjectOrListIsMaskedAndOtherValuesAreShownAsStored() {
        val stored = "{\"customBaseURL\":\"https://u:p@api.stub.invalid/?key=test-key-1234567890\",\"label\":\"Made up\",\"n\":[1,\"ws://api.stub.invalid/?t=test-key-0987654321\"]}"
        val shown = auditDisplayJSON(stored)
        assertNoneOf(shown, "test-key-1234567890", "test-key-0987654321", "u:p")
        // The same object with only its addresses changed (how the platform escapes it is not this test's matter).
        val decoded = ConfigValue.decode(shown) as ConfigValue.Obj
        assertEquals(ConfigValue.Str("https://\u2022\u2022\u2022@api.stub.invalid/?key=\u2022\u2022\u2022"), decoded.value["customBaseURL"])
        assertEquals(ConfigValue.Str("Made up"), decoded.value["label"])
        assertEquals(ConfigValue.Arr(listOf(ConfigValue.Int(1), ConfigValue.Str("ws://api.stub.invalid/?t=\u2022\u2022\u2022"))), decoded.value["n"])
        // Nothing to hide: the stored text itself, not a re-encoded copy.
        for (raw in listOf("{\"a\": 1,  \"u\":\"https://api.stub.invalid\"}", "[\"x\"]", "{\"apiKey\":\"\u2022\u2022\u2022 (hidden)\"}")) {
            assertEquals(raw, auditDisplayJSON(raw))
        }
    }

    // Hole 11, fixed: what the remove question promises

    @Test fun hole11_theRemoveQuestionDoesNotPromiseASignInThatMayNotExist() {
        val key = "provider_detail_remove_bearer_token_message"
        fun message(directory: java.io.File): String? = Regex("<string name=\"$key\">(.*?)</string>")
            .find(java.io.File(directory, "strings.xml").takeIf { it.exists() }?.readText().orEmpty())?.groupValues?.get(1)
        val resources = java.io.File("src/main/res")
        // A provider whose user never signed in has nothing to go back to: the text says what happens then.
        assertEquals("The provider goes back to its sign-in. If you are not signed in, it stops working until you sign in.",
            message(java.io.File(resources, "values")))
        val locales = resources.listFiles().orEmpty().filter { it.name.startsWith("values-") && java.io.File(it, "strings.xml").exists() }
        assertEquals(22, locales.size)
        val earlier = setOf("Dieser Anbieter verwendet dann wieder seine Anmeldung.", "Este proveedor volverá a usar su inicio de sesión.",
            "Ce fournisseur utilisera de nouveau sa connexion.", "此服务商将重新使用登录。", "このプロバイダーは再びサインインを使用します。")
        for (locale in locales) {
            val text = message(locale)
            assertTrue("${locale.name} carries the message", !text.isNullOrBlank())
            assertFalse("${locale.name} still carries the earlier promise", text in earlier)
        }
    }
}
