package com.usesenko.app.backup

import org.junit.Assert.assertEquals
import org.junit.Test
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

/**
 * Android's own cloud backup and device-to-device transfer copy none of Senko's private data: provider keys, tokens,
 * chats and the guest's folders stay on the phone. Read from the source manifest and rule files.
 */
class BackupExtractionRulesTest {
    private val android = "http://schemas.android.com/apk/res/android"
    private val domains = setOf(
        "root", "file", "database", "sharedpref", "external",
        "device_root", "device_file", "device_database", "device_sharedpref",
    )
    private val factory = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
    private fun parse(path: String) = factory.newDocumentBuilder().parse(File(path)).documentElement

    private fun children(parent: Element, tag: String): List<Element> =
        (0 until parent.childNodes.length).map { parent.childNodes.item(it) }.filterIsInstance<Element>().filter { it.tagName == tag }

    /**
     * Every domain excluded whole, and nothing included. The only narrower rule is Senko Code's own folder (build
     * machines, project settings), named on its own so it stays out if the file domain's rule is ever narrowed.
     */
    private fun assertExcludesEverything(section: Element, what: String) {
        assertEquals("$what includes nothing", emptyList<Element>(), children(section, "include"))
        val excluded = children(section, "exclude").groupBy({ it.getAttribute("domain") }, { it.getAttribute("path") })
        assertEquals("$what excludes every domain", domains, excluded.keys)
        excluded.forEach { (domain, paths) -> assertEquals("$what excludes all of $domain", ".", paths.first()) }
        assertEquals("$what names Code's folder too", listOf(".", "code/"), excluded["file"])
        excluded.filterKeys { it != "file" }.forEach { (domain, paths) -> assertEquals("$what: one rule for $domain", listOf("."), paths) }
    }

    @Test fun theManifestNamesBothRuleFiles() {
        val application = parse("src/main/AndroidManifest.xml").getElementsByTagName("application").item(0) as Element
        assertEquals("@xml/data_extraction_rules", application.getAttributeNS(android, "dataExtractionRules"))
        assertEquals("@xml/backup_rules", application.getAttributeNS(android, "fullBackupContent"))
    }

    @Test fun cloudBackupAndDeviceTransferCopyNothing() {
        val rules = parse("src/main/res/xml/data_extraction_rules.xml")
        assertEquals("data-extraction-rules", rules.tagName)
        assertExcludesEverything(children(rules, "cloud-backup").single(), "cloud backup")
        assertExcludesEverything(children(rules, "device-transfer").single(), "device transfer")
    }

    @Test fun fullBackupOnOlderAndroidCopiesNothing() {
        val rules = parse("src/main/res/xml/backup_rules.xml")
        assertEquals("full-backup-content", rules.tagName)
        assertExcludesEverything(rules, "full backup")
    }
}
