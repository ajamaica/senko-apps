package com.usesenko.app.sandbox.offload

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** While a publish sheet waits, android-shizuku-cli must not be a way for the agent to press its button. */
class ShizukuSheetGateTest {
    private fun refusal(vararg arguments: String, pending: Boolean = true) =
        ShizukuOffloadHandler.sheetRefusal(arguments.toList(), pending)

    @Test fun tapsKeysTextAndShellAreRefusedWhileASheetWaits() {
        for (arguments in listOf(
            listOf("input", "tap", "540", "1800"), listOf("input", "swipe", "1", "2", "3", "4"),
            listOf("input", "key", "KEYCODE_ENTER"), listOf("input", "text", "x"),
            listOf("exec", "input", "tap", "540", "1800"), listOf("exec", "sh", "-c", "sleep 2; input keyevent 66"),
            listOf("activity", "start", "--component", "com.usesenko.app/.MainActivity"),
            listOf("activity", "broadcast", "x"), listOf("settings", "set", "secure", "enabled_accessibility_services", "x"),
            listOf("permission", "appops", "x", "SYSTEM_ALERT_WINDOW", "allow"), listOf("package", "install", "/x.apk"),
            listOf("display", "set", "--density", "100"), listOf("file", "push", "a", "b"), listOf("user", "switch", "10"),
            listOf("something-new", "x"),
        )) {
            val result = refusal(*arguments.toTypedArray())
            assertNotNull(arguments.toString(), result)
            assertEquals(arguments.toString(), 1, result!!.exitCode)
            assertEquals("CONSENT_PENDING", JSONObject(result.output).getJSONObject("error").getString("code"))
        }
    }

    /** Through the handler itself, as the runtime calls it: the check sits in front of everything else it does. */
    @Test fun theHandlerRefusesWhileASheetWaits() {
        val handler = ShizukuOffloadHandler(android.content.ContextWrapper(null))
        fun run(vararg arguments: String) = handler.handle(
            com.usesenko.app.sandbox.NativeOffloadRequest(1, listOf("android-shizuku-cli") + arguments, emptyMap(), "/"),
        )
        assertEquals(0, run("--version").exitCode)
        com.usesenko.app.publish.PublishSheetPending.enter()
        try {
            for (arguments in listOf(arrayOf("input", "tap", "540", "1800"), arrayOf("exec", "input", "keyevent", "66"))) {
                val result = run(*arguments)
                assertEquals(1, result.exitCode)
                assertEquals("CONSENT_PENDING", JSONObject(result.output).getJSONObject("error").getString("code"))
            }
            assertEquals(0, run("--version").exitCode)
        } finally {
            com.usesenko.app.publish.PublishSheetPending.exit()
        }
    }

    @Test fun everyGroupTheToolDocumentsIsCovered() {
        for (group in ShizukuHelp.pages.keys - setOf("main", "service")) {
            assertNotNull(group, refusal(group, "anything"))
        }
    }

    @Test fun describingItselfStillWorksAndNothingIsRefusedWithoutASheet() {
        assertNull(refusal())
        assertNull(refusal("--help"))
        assertNull(refusal("--version"))
        assertNull(refusal("service", "status"))
        assertNull(refusal("input", "tap", "1", "2", pending = false))
        assertNull(refusal("exec", "id", pending = false))
    }
}
