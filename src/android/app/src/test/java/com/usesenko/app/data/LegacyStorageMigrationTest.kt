package com.usesenko.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class LegacyStorageMigrationTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun `old directory only is moved with its contents`() {
        val root = temp.root
        File(root, "minis-global/memory").mkdirs()
        File(root, "minis-global/memory/a.md").writeText("a")
        LegacyStorageMigration.move(File(root, "minis-global"), File(root, "senko-global"))
        assertFalse(File(root, "minis-global").exists())
        assertEquals("a", File(root, "senko-global/memory/a.md").readText())
    }

    @Test fun `new directory only is left alone`() {
        val root = temp.root
        File(root, "senko-sessions/s1").mkdirs()
        LegacyStorageMigration.move(File(root, "minis-sessions"), File(root, "senko-sessions"))
        assertTrue(File(root, "senko-sessions/s1").isDirectory)
        assertFalse(File(root, "minis-sessions").exists())
    }

    @Test fun `when both exist the new one wins and the old one is untouched`() {
        val root = temp.root
        File(root, "minis-config").mkdirs(); File(root, "minis-config/old.json").writeText("old")
        File(root, "senko-config").mkdirs(); File(root, "senko-config/new.json").writeText("new")
        LegacyStorageMigration.move(File(root, "minis-config"), File(root, "senko-config"))
        assertEquals("old", File(root, "minis-config/old.json").readText())
        assertEquals("new", File(root, "senko-config/new.json").readText())
        assertFalse(File(root, "senko-config/old.json").exists())
    }

    @Test fun `sqlite moves with its companions and never mixes two databases`() {
        val root = temp.root
        for (suffix in listOf("", "-wal", "-shm")) File(root, "minis.db$suffix").writeText("old$suffix")
        LegacyStorageMigration.moveSqlite(File(root, "minis.db"), File(root, "senko.db"))
        for (suffix in listOf("", "-wal", "-shm")) assertEquals("old$suffix", File(root, "senko.db$suffix").readText())
        assertFalse(File(root, "minis.db").exists())

        File(root, "minis.db").writeText("stale"); File(root, "minis.db-wal").writeText("stale-wal")
        LegacyStorageMigration.moveSqlite(File(root, "minis.db"), File(root, "senko.db"))
        assertEquals("old", File(root, "senko.db").readText())
        assertEquals("old-wal", File(root, "senko.db-wal").readText())
        assertTrue(File(root, "minis.db-wal").exists())
    }

    @Test fun `old host paths point at the renamed folders`() {
        val base = "/data/user/0/com.usesenko.app/files"
        assertEquals("$base/senko-sessions/s1/workspace/a.png",
            LegacyStorageMigration.normalizeHostPath("$base/minis-sessions/s1/workspace/a.png"))
        assertEquals("$base/senko-global", LegacyStorageMigration.normalizeHostPath("$base/minis-global"))
        assertEquals("$base/minis-globalx/a", LegacyStorageMigration.normalizeHostPath("$base/minis-globalx/a"))
        assertEquals("/sdcard/minis-sessions/a", LegacyStorageMigration.normalizeHostPath("/sdcard/minis-sessions/a"))
    }
}
