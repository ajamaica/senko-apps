package com.usesenko.app.office.docs

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.core.DocsCommand
import com.usesenko.app.office.core.DocsEnvironment
import com.usesenko.app.office.core.DocsShowResult
import com.usesenko.app.office.docs.core.DocsEngineCore
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

/**
 * `senko-docs` with its document work on the Rust core (D3), as the app runs it, replayed against
 * the expectations the core gives (src/shared/docs/wordcraft/ai/command-cases.json, in the test
 * APK's assets: new block ids, WordCraft's model). Cases about editors that are open, PDF export
 * and the old engine stay in the JVM DocsCommandTest. iOS: DocsCommandCoreTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class DocsCommandCoreTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().context
    private val assets get() = context.assets

    private fun bytes(path: String): ByteArray = assets.open(path).use { it.readBytes() }

    @Test
    fun sharedCommandCasesOnTheRustCore() = runBlocking {
        val cases = JSONObject(bytes("wordcraft/ai/command-cases.json").toString(Charsets.UTF_8)).getJSONArray("cases")
        val failures = mutableListOf<String>()
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            val name = case.getString("name")
            // Editors and PDFs aren't the core's: those cases stay with the JVM test.
            if (case.has("show")) continue
            val args = case.getJSONArray("args").let { a -> List(a.length()) { a.getString(it) } }
            if ("pdf" in args) continue
            val root = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "docs-core-${UUID.randomUUID()}")
            val documents = File(root, "Documents").apply { mkdirs() }
            val workspace = File(root, "workspace").apply { mkdirs() }
            try {
                val files = case.getJSONObject("files")
                for (file in files.keys()) {
                    val source = files.getString(file)
                    if (source.startsWith("text:")) File(documents, file).writeText(source.removePrefix("text:"))
                    else File(documents, file).writeBytes(bytes("$source.docx"))
                }
                val inputs = case.getJSONObject("inputs")
                val locked = case.optJSONArray("locked")?.let { a -> List(a.length()) { a.getString(it) } }.orEmpty()
                val env = DocsEnvironment(
                    documentsDir = documents,
                    template = { template ->
                        if (case.optString("template") == "missing") throw java.io.FileNotFoundException(template)
                        bytes("templates/$template.docx")
                    },
                    readInput = { path -> if (inputs.has(path)) inputs.getString(path) else null },
                    resolveOutput = { path ->
                        val prefix = "/var/senko/workspace/"
                        if (path.startsWith(prefix)) File(workspace, path.removePrefix(prefix)) else null
                    },
                    openDocument = { null },
                    showInEditor = { DocsShowResult.SHOWN },
                    isLocked = { path -> locked.any { path.startsWith(it) } },
                    openCore = { fileName, file -> DocsEngineCore.open(fileName, file) },
                )
                val before = documents.list().orEmpty().sorted()
                val result = DocsCommand.run(args, env)
                fun check(what: String, ok: Boolean) {
                    if (!ok) failures += "$name: $what"
                }
                check("exit ${result.exit}", result.exit == case.getInt("exit"))
                check("code ${result.code}", result.code == (if (case.has("code")) case.getString("code") else null))
                if (case.has("message")) check("message ${result.message}", result.message == case.getString("message"))
                if (case.has("data")) check("data ${result.data}", same(case.get("data"), result.data))
                if (case.has("code")) check("a refused command writes nothing", documents.list().orEmpty().sorted() == before)
                case.optJSONArray("listing")?.let { listing ->
                    check("listing", documents.list().orEmpty().sorted() == List(listing.length()) { listing.getString(it) })
                }
                case.optJSONObject("exported")?.let { exported ->
                    for (path in exported.keys()) check("exported $path", File(workspace, path).readText() == exported.getString(path))
                }
            } finally {
                root.deleteRecursively()
            }
        }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    private fun same(a: Any?, b: Any?): Boolean = when {
        a is JSONObject && b is JSONObject -> a.length() == b.length() && a.keys().asSequence().all { b.has(it) && same(a.get(it), b.get(it)) }
        a is JSONArray && b is JSONArray -> a.length() == b.length() && (0 until a.length()).all { same(a.get(it), b.get(it)) }
        a is Number && b is Number -> a.toDouble() == b.toDouble()
        else -> a == b
    }
}
