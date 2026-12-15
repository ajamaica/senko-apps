package com.usesenko.app.config

import com.usesenko.app.config.audit.ConfigAuditActor
import com.usesenko.app.config.audit.ConfigAuditEntry
import com.usesenko.app.config.audit.ConfigAuditStatus
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * What the configuration confirmation shows and the configuration history
 * records of a value that is a URL: never its user-info, never a query value.
 * Made-up values only.
 */
class ConfigUrlRedactionTest {
    private val mask = "•••"
    private val secretUrl = "https://made-up-user:made-up-pass@api.stub.invalid/v1?key=test-key-1234567890&api-version=1"
    private val shownUrl = "https://$mask@api.stub.invalid/v1?key=$mask&api-version=$mask"

    private fun assertHides(text: String) {
        for (secret in listOf("test-key-1234567890", "made-up-user", "made-up-pass")) {
            assertFalse("'$text' must not contain '$secret'", text.contains(secret))
        }
    }

    // The value

    @Test fun aUrlLosesItsUserInfoAndItsQueryValuesAtAnyDepth() {
        assertEquals(ConfigValue.Str(shownUrl), ConfigValue.Str(secretUrl).redactingUrls())
        val nested = ConfigValue.Obj(linkedMapOf(
            "customBaseURL" to ConfigValue.Str(secretUrl),
            "label" to ConfigValue.Str("Made up"),
            "list" to ConfigValue.Arr(listOf(ConfigValue.Int(1), ConfigValue.Str(secretUrl))),
        ))
        val shown = nested.redactingUrls()
        assertHides(shown.jsonString())
        assertEquals(ConfigValue.Str(shownUrl), (shown as ConfigValue.Obj).value["customBaseURL"])
        assertEquals(ConfigValue.Str("Made up"), shown.value["label"])
        assertEquals(ConfigValue.Arr(listOf(ConfigValue.Int(1), ConfigValue.Str(shownUrl))), shown.value["list"])
    }

    @Test fun whatIsNotAUrlOrHasNothingToHideIsUnchanged() {
        for (value in listOf(
            ConfigValue.Str("https://api.stub.invalid/v1"), ConfigValue.Str("Made-Up-Agent/1"), ConfigValue.Str("\$\$MADE_UP"),
            ConfigValue.Str("$mask (hidden)"), ConfigValue.Str("me@stub.invalid"), ConfigValue.Str(""),
            ConfigValue.Bool(true), ConfigValue.Int(3), ConfigValue.Double(0.5), ConfigValue.Null,
        )) assertEquals(value, value.redactingUrls())
    }

    @Test fun anAddressInsideOtherTextIsRedactedToo() {
        // A trailing line break, words in front, no scheme, another scheme: none of them lets a key through.
        for ((given, shown) in listOf(
            "$secretUrl\n" to "$shownUrl\n",
            "see $secretUrl" to "see $shownUrl",
            "made-up-user:made-up-pass@api.stub.invalid/?key=test-key-1234567890" to "$mask@api.stub.invalid/?key=$mask",
            "jdbc:postgresql://made-up-user:made-up-pass@db.stub.invalid/x" to "jdbc:postgresql://$mask@db.stub.invalid/x",
            "https://hooks.stub.invalid/x?test-key-1234567890" to "https://hooks.stub.invalid/x?$mask",
        )) {
            assertEquals(ConfigValue.Str(shown), ConfigValue.Str(given).redactingUrls())
            assertHides(shown)
        }
    }

    // The confirmation

    @Test fun theConfirmationShowsAUrlWithoutItsSecrets() {
        val row = ConfigWriteCommands.confirmationItem(
            name = "Base URL", path = "providers.made-up.customBaseURL", verb = "set", risk = ConfigRisk.NORMAL,
            before = ConfigValue.Str(secretUrl), after = ConfigValue.Str(secretUrl), auditAfter = ConfigValue.Str(secretUrl),
        )
        assertEquals("\"$shownUrl\"", row.oldDisplay)
        assertEquals("\"$shownUrl\"", row.newDisplay)
        // A removal shows what goes, an addition what comes; both without the secrets.
        val removal = ConfigWriteCommands.confirmationItem("n", "p.remove", "remove", ConfigRisk.DESTRUCTIVE,
            before = ConfigValue.Null, after = ConfigValue.Str(secretUrl), auditAfter = ConfigValue.Str(secretUrl))
        assertEquals("\"$shownUrl\"", removal.oldDisplay)
        assertEquals("", removal.newDisplay)
        val addition = ConfigWriteCommands.confirmationItem("n", "p.append", "add", ConfigRisk.NORMAL,
            before = ConfigValue.Null, after = ConfigValue.Obj(mapOf("url" to ConfigValue.Str(secretUrl))),
            auditAfter = ConfigValue.Obj(mapOf("url" to ConfigValue.Str(secretUrl))))
        assertEquals("", addition.oldDisplay)
        assertHides(addition.newDisplay)
        assertEquals(ConfigValue.Obj(mapOf("url" to ConfigValue.Str(shownUrl))), ConfigValue.decode(addition.newDisplay))
    }

    @Test fun theConfirmationShowsOtherValuesAsBefore() {
        val row = ConfigWriteCommands.confirmationItem("Name", "providers.made-up.label", "set", ConfigRisk.NORMAL,
            before = ConfigValue.Str("Old"), after = ConfigValue.Str("New"), auditAfter = ConfigValue.Str("New"))
        assertEquals("\"Old\"", row.oldDisplay)
        assertEquals("\"New\"", row.newDisplay)
        assertEquals("providers.made-up.label", row.path)
        assertEquals("set", row.verb)
    }

    // The history

    @Test fun theHistoryRecordsAUrlWithoutItsSecrets() {
        val (old, new) = ConfigWriteCommands.recordedValues(ConfigValue.Str(secretUrl), ConfigValue.Str(secretUrl))
        assertHides(old)
        assertHides(new)
        assertEquals(ConfigValue.Str(shownUrl), ConfigValue.decode(old))
        assertEquals(ConfigValue.Str(shownUrl), ConfigValue.decode(new))
        // Other values are recorded as they are.
        assertEquals("true" to "null", ConfigWriteCommands.recordedValues(ConfigValue.Bool(true), ConfigValue.Null))
    }

    private fun entry(old: String, new: String) = ConfigAuditEntry(
        id = "made-up", at = 0, actor = ConfigAuditActor.AGENT, sessionId = null, scope = "providers",
        key = "providers.made-up.customBaseURL", oldValueJSON = old, newValueJSON = new, confirmedAt = 0,
        status = ConfigAuditStatus.APPLIED, revertOf = null, caption = null,
    )

    @Test fun anEntryRecordedBeforeTheFixIsHandedOutWithoutItsSecrets() {
        val stored = ConfigValue.Str(secretUrl).jsonString()
        assertEquals(ConfigValue.Str(shownUrl), ConfigValue.decode(ConfigAuditCommands.shownValue(stored)))
        // Nothing to hide, or not JSON at all: the stored text itself.
        for (raw in listOf("{\"a\": 1}", "\"Made up\"", "null", "\"broken", "")) assertSame(raw, ConfigAuditCommands.shownValue(raw))
    }

    @Test fun aValueThatWasRecordedWithAHiddenPartCannotBePutBack() {
        val redacted = ConfigValue.Str(shownUrl).jsonString()
        val refusal = ConfigAuditCommands.revertRefusal(entry(old = redacted, new = "\"https://api.stub.invalid\""))
        assertEquals("not_revertable", refusal!!.getString("error"))
        assertFalse(refusal.getBoolean("ok"))
        // A value without a hidden part goes back as before, whatever the newer value holds.
        assertNull(ConfigAuditCommands.revertRefusal(entry(old = "\"https://api.stub.invalid/v1\"", new = redacted)))
        assertNull(ConfigAuditCommands.revertRefusal(entry(old = "null", new = "\"$mask (hidden)\"")))
    }

    @Test fun aValueWithAHiddenAddressPartIsRefusedBeforeItIsWritten() {
        for (shown in listOf(
            ConfigValue.Str(shownUrl), ConfigValue.Str("https://$mask"), ConfigValue.Str("see https://h.stub.invalid/?k=$mask"),
            ConfigValue.Obj(mapOf("customBaseURL" to ConfigValue.Str("https://$mask@api.stub.invalid"))),
            ConfigValue.Arr(listOf(ConfigValue.Str("plain"), ConfigValue.Str("https://h.stub.invalid/#$mask"))),
        )) {
            val refusal = ConfigWriteCommands.redactedValueRefusal("providers.made-up.customBaseURL", shown)
            assertEquals("redacted_value", refusal!!.getString("error"))
            assertFalse(refusal.getBoolean("ok"))
            // The reply tells the assistant what happened and what to do instead.
            assertTrue(refusal.getString("reason").contains("providers.made-up.customBaseURL"))
            assertTrue(refusal.getString("reason").contains("not written"))
        }
        for (real in listOf(ConfigValue.Str(secretUrl), ConfigValue.Str("Made up"), ConfigValue.Str("$mask (hidden)"), ConfigValue.Null,
            ConfigValue.Obj(mapOf("label" to ConfigValue.Str("a $mask b"))))) {
            assertNull(ConfigWriteCommands.redactedValueRefusal("p", real))
        }
    }

    @Test fun theHistoryScreenKnowsWhichEntriesCannotBeReverted() {
        assertFalse(ConfigAuditCommands.canBePutBack(entry(old = ConfigValue.Str(shownUrl).jsonString(), new = "null")))
        assertTrue(ConfigAuditCommands.canBePutBack(entry(old = ConfigValue.Str(secretUrl).jsonString(), new = "null")))
        assertTrue(ConfigAuditCommands.canBePutBack(entry(old = "true", new = "false")))
    }

    @Test fun theDisplayFormOfAHiddenKeyIsRefusedForAKeyFieldOnly() {
        val hidden = ConfigValue.Str("$mask (hidden)")
        for (path in listOf("providers.made-up.apiKey", "providers.made-up.oauthToken", "providers.made-up.manualOAuthToken")) {
            val refusal = ConfigWriteCommands.redactedValueRefusal(path, hidden)
            assertEquals("redacted_value", refusal!!.getString("error"))
            assertTrue(refusal.getString("reason").contains(path))
        }
        // A new entry that carries the display form in a key of its own.
        val entry = ConfigValue.Obj(mapOf("label" to ConfigValue.Str("Made up"), "apiKey" to hidden))
        assertEquals("redacted_value", ConfigWriteCommands.redactedValueRefusal("providers.append", entry)!!.getString("error"))
        // Anywhere else the same characters are ordinary text: a note or a prompt may hold them.
        assertNull(ConfigWriteCommands.redactedValueRefusal("soul.prompt", hidden))
        assertNull(ConfigWriteCommands.redactedValueRefusal("providers.made-up.label", ConfigValue.Str("My $mask provider")))
        assertNull(ConfigWriteCommands.redactedValueRefusal("providers.append", ConfigValue.Obj(mapOf("label" to hidden))))
        // A real key, or a reference to one, is written.
        assertNull(ConfigWriteCommands.redactedValueRefusal("providers.made-up.apiKey", ConfigValue.Str("test-key-1234567890")))
        assertNull(ConfigWriteCommands.redactedValueRefusal("providers.made-up.apiKey", ConfigValue.Str("\$\$MADE_UP")))
    }

    @Test fun aNoteOrPromptThatHoldsTheMarkIsWrittenAndStaysRevertable() {
        for (text in listOf("Show passwords as password=$mask", mask, "Hide keys: key=$mask, token=$mask", "$mask (hidden)")) {
            assertNull(text, ConfigWriteCommands.redactedValueRefusal("soul.prompt", ConfigValue.Str(text)))
            assertTrue(text, ConfigAuditCommands.canBePutBack(entry(old = ConfigValue.Str(text).jsonString(), new = "null")))
            assertNull(ConfigAuditCommands.revertRefusal(entry(old = ConfigValue.Str(text).jsonString(), new = "null")))
        }
        // The mark inside an address is still a display, wherever the address stands.
        for (text in listOf("https://$mask@h.stub.invalid/x", "https://h.stub.invalid/x?key=$mask", "https://$mask", "see https://h.stub.invalid/?a=$mask now")) {
            assertEquals(text, "redacted_value", ConfigWriteCommands.redactedValueRefusal("soul.prompt", ConfigValue.Str(text))!!.getString("error"))
            assertFalse(text, ConfigAuditCommands.canBePutBack(entry(old = ConfigValue.Str(text).jsonString(), new = "null")))
        }
        // And a key field still refuses the text its key is displayed as.
        assertEquals("redacted_value",
            ConfigWriteCommands.redactedValueRefusal("providers.made-up.apiKey", ConfigValue.Str("$mask (hidden)"))!!.getString("error"))
    }
}
