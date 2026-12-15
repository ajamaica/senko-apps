package com.usesenko.app.config

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.SenkoApp
import com.usesenko.app.config.audit.ConfigAuditActor
import com.usesenko.app.config.audit.ConfigAuditEntry
import com.usesenko.app.config.audit.ConfigAuditLog
import com.usesenko.app.config.audit.ConfigAuditStatus
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import java.util.UUID
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The configuration commands end to end, through the app's own registry and
 * history, on a made-up provider that is removed again: what the assistant is
 * handed (the result of a write, the history, a read) never carries what a
 * URL may hide, and a text with a hidden part is never written back. Nothing
 * here reaches a network; no confirmation is shown (the commands are called
 * the way an already confirmed change calls them).
 */
@RunWith(AndroidJUnit4::class)
class ConfigSecretsIntegrationTest {
    private val app = ApplicationProvider.getApplicationContext<SenkoApp>()
    private val id = "made-up-" + UUID.randomUUID()
    private val path = "providers.$id.customBaseURL"
    private val mask = "•••"
    private val secretUrl = "https://made-up-user:made-up-pass@api.stub.invalid/v1?key=test-key-1234567890"
    private val shownUrl = "https://$mask@api.stub.invalid/v1?key=$mask"
    private var wasEnabled = true

    @Before fun addProvider() {
        val deadline = System.currentTimeMillis() + 20_000
        while (!app.subsystemsReady() && System.currentTimeMillis() < deadline) Thread.sleep(50)
        assertTrue(app.subsystemsReady())
        wasEnabled = SenkoConfigPermissionStore.isEnabled
        SenkoConfigPermissionStore.setEnabled(true)
        app.providerRepository.addInstance(ProviderInstance(id, "Made-up $id", ProviderType.openAI, ProviderCredential.apiKey,
            isEnabled = false, createdAt = 1))
    }

    @After fun removeProvider() {
        app.providerRepository.removeInstance(id)
        SenkoConfigPermissionStore.setEnabled(wasEnabled)
    }

    private fun stored() = app.providerRepository.instance(id)!!.customBaseURL
    private fun set(value: String): JSONObject = runBlocking {
        ConfigBridge.performWriteBatch(JSONArray().put(JSONObject().put("path", path).put("value_json", JSONObject.quote(value))),
            "made-up change", "agent", null, skipConfirmation = true)
    }
    private fun assertHides(text: String) {
        for (secret in listOf("test-key-1234567890", "made-up-user", "made-up-pass")) {
            assertFalse("'$text' must not contain '$secret'", text.contains(secret))
        }
    }

    @Test fun theResultOfAWriteTheHistoryAndAReadHideWhatAUrlCarries() {
        val result = set(secretUrl)
        assertTrue(result.toString(), result.getBoolean("ok"))
        // The setting holds the value as given; everything handed back does not.
        assertEquals(secretUrl, stored())
        assertHides(result.toString())
        assertEquals("\"$shownUrl\"", result.getJSONArray("applied").getJSONObject(0).getString("new"))

        val auditId = result.getJSONArray("audit_ids").getString(0)
        val recorded = ConfigAuditLog.get().get(auditId)!!
        assertHides(recorded.oldValueJSON + recorded.newValueJSON)
        assertEquals(ConfigValue.Str(shownUrl), ConfigValue.decode(recorded.newValueJSON))
        assertHides(ConfigBridge.auditList(200, "providers").toString())
        assertHides(ConfigBridge.auditGet(auditId).toString())

        val read = ConfigBridge.readField(path)
        assertTrue(read.toString(), read.getBoolean("ok"))
        assertHides(read.toString())
        assertEquals(ConfigValue.Str(shownUrl), ConfigValue.decode(read.getString("value")))
        // A filter cannot be used to ask whether the hidden part holds a given text.
        assertEquals(0, ConfigBridge.readField(path, filter = "test-key-1234567890").getInt("matched"))
    }

    @Test fun aValueWithAHiddenPartIsNeverWrittenBack() {
        assertTrue(set(secretUrl).getBoolean("ok"))
        // The assistant sets what it was shown.
        for (shown in listOf(shownUrl, "https://$mask@api.stub.invalid/v1", "https://api.stub.invalid/v1?key=$mask", "https://$mask")) {
            val refused = set(shown)
            assertFalse(refused.toString(), refused.optBoolean("ok"))
            assertEquals("redacted_value", refused.getString("error"))
            assertTrue(refused.getString("reason"), refused.getString("reason").contains(path))
            assertEquals("the setting is untouched", secretUrl, stored())
        }
        // A real value is still written.
        assertTrue(set("https://api.stub.invalid/v2").getBoolean("ok"))
        assertEquals("https://api.stub.invalid/v2", stored())
    }

    @Test fun anEntryRecordedWithAHiddenPartCannotBeRevertedAndOneRecordedInClearCan() {
        assertTrue(set(secretUrl).getBoolean("ok"))
        val second = set("https://api.stub.invalid/v2")
        // The earlier value of the second change was recorded redacted: there is nothing to put back.
        val refused = ConfigBridge.auditRevert(second.getJSONArray("audit_ids").getString(0), "user-revert", null, skipConfirmation = true)
        assertFalse(refused.toString(), refused.optBoolean("ok"))
        assertEquals("not_revertable", refused.getString("error"))
        assertEquals("https://api.stub.invalid/v2", stored())

        // An entry from before the history redacted URLs holds its earlier value in clear: it is shown redacted,
        // and it still reverts to the real value.
        val old = ConfigAuditEntry(UUID.randomUUID().toString(), System.currentTimeMillis(), ConfigAuditActor.AGENT, null, "providers", path,
            ConfigValue.Str(secretUrl).jsonString(), ConfigValue.Str("https://api.stub.invalid/v2").jsonString(),
            System.currentTimeMillis(), ConfigAuditStatus.APPLIED, null, null)
        ConfigAuditLog.get().append(old)
        assertHides(ConfigBridge.auditGet(old.id).toString())
        val reverted = ConfigBridge.auditRevert(old.id, "user-revert", null, skipConfirmation = true)
        assertTrue(reverted.toString(), reverted.optBoolean("ok"))
        assertEquals(secretUrl, stored())
        assertHides(reverted.toString())
    }
}
