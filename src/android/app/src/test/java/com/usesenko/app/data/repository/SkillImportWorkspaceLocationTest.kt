package com.usesenko.app.data.repository

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Where an import works: `noBackupFilesDir/skill-imports`, which no guest mount, no shared file and no backup reaches.
 * Read from the sources and resources, so a later change to any of them that would reach it fails here.
 */
class SkillImportWorkspaceLocationTest {
    private fun source(path: String) = File("src/main/java/com/usesenko/app", path).readText()
    private fun resource(path: String) = File("src/main", path).readText()

    @Test fun theRepositoryWorksInNoBackupFilesDirSkillImportsAndSweepsTheEarlierPlace() {
        val repository = source("data/repository/skills/SkillRepository.kt")
        assertTrue(repository.contains("workspaces = { File(context.noBackupFilesDir, \"skill-imports\") }"))
        assertTrue(repository.contains("earlierWorkspaces = { File(context.filesDir, \"skill-imports\") }"))
    }

    @Test fun noGuestMountNoSharedFileAndNoInAppBackupReachesIt() {
        val kernel = source("sandbox/SandboxKernel.kt")
        // The guest sees four folders under senko-global, a chat's own folders, the runtime and connected folders.
        assertTrue(kernel.contains("private val sharedFolderNames = listOf(\"memory\", \"skills\", \"shared\", \"mcp-servers\")"))
        assertFalse(kernel.contains("skill-imports"))
        assertFalse(resource("res/xml/file_provider_paths.xml").contains("skill-imports"))
        assertFalse(resource("res/xml/file_provider_paths.xml").contains("no_backup"))
        assertFalse(Regex("<files-path[^>]*path=\"(\\.?/?)\"").containsMatchIn(resource("res/xml/file_provider_paths.xml")))
        val exporter = source("backup/orchestration/BackupExporter.kt")
        assertFalse(exporter.contains("skill-imports"))
        assertFalse("the in-app backup reads named folders only, never the whole files folder",
            exporter.contains("trees.export(context.filesDir,") || exporter.contains("context.filesDir.walk"))
    }

    @Test fun theAppsBackupRulesIncludeNothing() {
        // The platform itself leaves the no-backup folder out of cloud backup and device transfer, and the rules
        // (BackupExtractionRulesTest) exclude every domain and include nothing that could bring it back.
        val manifest = resource("AndroidManifest.xml")
        assertTrue(manifest.contains("android:fullBackupContent=\"@xml/backup_rules\""))
        assertTrue(manifest.contains("android:dataExtractionRules=\"@xml/data_extraction_rules\""))
        assertFalse(resource("res/xml/backup_rules.xml").contains("<include"))
        assertFalse(resource("res/xml/data_extraction_rules.xml").contains("<include"))
    }
}
