package com.usesenko.app.localization

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element

/** Resource-only regression checks; no emulator or Android runtime required. */
class TranslationResourcesTest {
    private val resources = File("src/main/res")

    private fun entries(directory: File): List<Element> = directory.listFiles()
        .orEmpty()
        .filter { it.extension == "xml" }
        .flatMap { file ->
            val document = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file)
            val children = document.documentElement.childNodes
            (0 until children.length).mapNotNull { children.item(it) as? Element }
        }
        .filter { it.tagName in setOf("string", "plurals", "string-array") }

    @Test
    fun `every localized message has a default fallback`() {
        assertTrue("resource directory must exist", resources.isDirectory)
        val defaults = entries(File(resources, "values"))
            .map { it.tagName to it.getAttribute("name") }.toSet()
        val missing = resources.listFiles().orEmpty()
            .filter { it.isDirectory && it.name.startsWith("values-") }
            .flatMap { directory ->
                entries(directory)
                    .filter { (it.tagName to it.getAttribute("name")) !in defaults }
                    .map { "${directory.name}/${it.tagName}/${it.getAttribute("name")}" }
            }
        assertTrue("localized resources without default fallback: $missing", missing.isEmpty())
    }

}
