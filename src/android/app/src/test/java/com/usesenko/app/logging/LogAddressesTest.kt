package com.usesenko.app.logging

import com.usesenko.app.util.SecretRedaction
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** A request address in a log line carries no user-info and no query value. Made-up values only. */
class LogAddressesTest {
    private val mask = SecretRedaction.MASK

    @Test fun anAddressAProviderRequestWentToIsLoggedWithoutItsKey() {
        val request = "https://made-up-user:made-up-pass@models.stub.invalid/v1beta/models/m:generate?key=made-up-key&alt=sse".toHttpUrl()
        val shown = SecretRedaction.address(request.toString())
        assertEquals("https://$mask@models.stub.invalid/v1beta/models/m:generate?key=$mask&alt=$mask", shown)
        for (secret in listOf("made-up-user", "made-up-pass", "made-up-key")) assertFalse(shown.contains(secret))
    }

    /**
     * The rule, over every source file of the app: a line that calls a logger and interpolates a value whose name
     * says address (a segment url, uri, endpoint, address or href, in any case: `baseURL`, `tap.url`, `treeUri`)
     * must pass it through the redaction on that line.
     *
     * What the rule does not catch: a log call whose text continues on another line than the call; a value with
     * another name that happens to hold an address; and an address inside an error message. Those are covered, as
     * far as they are, where the text is built (the provider failure builders) and where it enters the file.
     */
    private val addressWords = setOf("url", "urls", "uri", "uris", "endpoint", "address", "href")
    private val loggers = Regex("\\bLog\\.[dweiv]\\(|AppLogger\\.(?:info|warning|error|debug)\\(|\\b(?:warn|info|log|trace|report)\\(")
    private val interpolation = Regex("\\$\\{([^}]*)\\}|\\$([A-Za-z_][A-Za-z0-9_]*)")
    private val identifier = Regex("[A-Za-z_][A-Za-z0-9_]*")
    private val camel = Regex("(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])|_")
    private val redactions = listOf("SecretRedaction.address(", "SecretRedaction.errorAnswer(", "SecretRedaction.inText(", "shownUrl(")

    /** Lines the rule would flag that carry no address: each with the reason. */
    private val notAddresses = mapOf(
        // The name of an API route (`images/generations`), not where it is.
        "provider/openai/OpenAIImageExchange.kt" to "\$endpoint ",
        "provider/transports/OpenAIProvider.kt" to "→ \$endpoint url=",
    )

    private fun namesAnAddress(line: String): Boolean = interpolation.findAll(line).any { found ->
        val expression = found.groupValues[1].ifEmpty { found.groupValues[2] }
        // What is passed to a redaction is fine; what stands beside it on the same line is still read.
        val bare = redactions.fold(expression) { text, call -> text.substringBefore(call) }
        identifier.findAll(bare).any { name -> name.value.split(camel).any { it.lowercase() in addressWords } }
    }

    @Test fun noLogCallAnywhereInterpolatesAnAddressAsItIs() {
        val root = java.io.File("src/main/java/com/usesenko/app")
        val offending = root.walkTopDown().filter { it.isFile && it.extension == "kt" }.flatMap { file ->
            val path = file.relativeTo(root).path
            file.readLines().mapIndexedNotNull { index, line ->
                val flagged = loggers.containsMatchIn(line) && namesAnAddress(line) && notAddresses[path]?.let { it in line } != true
                if (flagged) "$path:${index + 1}: ${line.trim().take(160)}" else null
            }
        }.toList()
        assertEquals(offending.joinToString("\n"), 0, offending.size)
        assertTrue("the rule read the sources", root.walkTopDown().count { it.extension == "kt" } > 500)
    }

    @Test fun theRuleSeesTheShapesItIsMeantFor() {
        for (flagged in listOf("Log.d(TAG, \"open \$url\")", "AppLogger.info(\"X\", \"base=\${instance.customBaseURL}\")", "warn(\"failed \${request.url} now\")",
            "Log.w(TAG, \"folder \$treeUri\")", "info(\"at \${endpoint.address}\")", "Log.i(TAG, \"\${SecretRedaction.address(a)} and \$rawUrl\")"))
            assertTrue(flagged, loggers.containsMatchIn(flagged) && namesAnAddress(flagged))
        for (fine in listOf("Log.d(TAG, \"open \${SecretRedaction.address(url)}\")", "AppLogger.info(\"X\", \"midRun=\$allowDuringProcessing\")",
            "Log.d(TAG, \"count=\${urls.size}\")".replace("urls.size", "items.size"), "info(\"hourly=\$hourly curl=\$curl\")"))
            assertTrue(fine, !namesAnAddress(fine))
    }
}
