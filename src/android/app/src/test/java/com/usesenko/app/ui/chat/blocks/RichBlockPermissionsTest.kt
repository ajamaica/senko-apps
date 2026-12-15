package com.usesenko.app.ui.chat.blocks

import com.usesenko.app.sandbox.offload.OffloadGate
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RichBlockPermissionsTest {
    private val asked = mutableListOf<Pair<String, String>>()
    private val askYes: suspend (String, String) -> Boolean = { tool, title -> asked += tool to title; true }

    @Test fun commandWithoutEntryIsRefusedWithoutAsking() = runTest {
        assertFalse(RichBlockPermissions.check("android-reminders", OffloadGate.commandPermissions, askYes))
        assertTrue(asked.isEmpty())
    }

    @Test fun healthCommandIsRefusedWithoutAsking() = runTest {
        assertFalse(RichBlockPermissions.check("android-health", OffloadGate.commandPermissions, askYes))
        assertTrue(asked.isEmpty())
        assertFalse(com.usesenko.app.offload.OffloadPermissionManager.toolRegistry.any { it.toolName == "health" })
    }

    @Test fun accessibilityCommandIsRefusedWithoutAsking() = runTest {
        assertFalse(RichBlockPermissions.check("android-a11y-cli", OffloadGate.commandPermissions, askYes))
        assertTrue(asked.isEmpty())
        assertFalse(com.usesenko.app.offload.OffloadPermissionManager.toolRegistry.any { it.toolName == "a11y_cli" })
    }

    @Test fun commandWithEntryAsksWithTheHandlersToolAndLabel() = runTest {
        assertTrue(RichBlockPermissions.check("android-calendar", OffloadGate.commandPermissions, askYes))
        assertEquals(listOf("calendar" to "android-calendar"), asked)
    }

    @Test fun denialIsPassedThrough() = runTest {
        assertFalse(RichBlockPermissions.check("android-calendar") { _, _ -> false })
    }

    @Test fun missingEntriesAreReported() {
        val allowlist = mapOf(
            "demo" to mapOf("android-calendar" to setOf("create"), "android-reminders" to setOf("complete")),
            "other" to mapOf("android-reminders" to setOf("complete")),
        )
        assertEquals(listOf("android-reminders"), RichBlockPermissions.missingEntries(allowlist, OffloadGate.commandPermissions))
    }

    @Test fun everyAllowlistedCommandHasAPermissionEntry() {
        assertEquals(emptyList<String>(), RichBlockPermissions.missingEntries(RichBlockCommandPolicy.allowlist))
    }
    /** senko-docs writes check "documents" (ruling 5, SPEC B.11), and it starts at Ask Once. */
    @Test fun senkoDocsChecksTheDocumentsPermissionAskingOnceByDefault() {
        assertEquals("documents" to "senko-docs", OffloadGate.commandPermissions["senko-docs"])
        val info = com.usesenko.app.offload.OffloadPermissionManager.toolRegistry.single { it.toolName == "documents" }
        assertEquals("Documents", info.displayName)
        assertEquals(com.usesenko.app.offload.OffloadPermissionManager.PermissionCategory.PRIVACY, info.category)
        assertEquals(com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel.ASK_ONCE, info.defaultLevel)
        assertTrue(info.showInSettings)
    }

    /** senko-sheets writes check a dedicated "Sheets" entry under their own tool id, as Slides (agent.md "Permissions"). */
    @Test fun senkoSheetsChecksItsOwnSheetsPermissionAskingOnceByDefault() {
        assertEquals("sheets" to "senko-sheets", OffloadGate.commandPermissions["senko-sheets"])
        val info = com.usesenko.app.offload.OffloadPermissionManager.toolRegistry.single { it.toolName == "sheets" }
        assertEquals("Sheets", info.displayName)
        assertEquals(com.usesenko.app.offload.OffloadPermissionManager.PermissionCategory.PRIVACY, info.category)
        assertEquals(com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel.ASK_ONCE, info.defaultLevel)
        assertTrue(info.showInSettings)
        assertEquals(com.usesenko.app.office.sheets.agent.SheetsAgent.PERMISSION to com.usesenko.app.office.sheets.agent.SheetsAgent.TOOL, OffloadGate.commandPermissions["senko-sheets"])
    }
}
