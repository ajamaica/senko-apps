package com.usesenko.app.ui.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

/** Folder ids reach navigation routes, so ids and order are a contract. */
class SharedFolderRegistryTest {
    @Test fun idsAreFixedAndInDisplayOrder() {
        assertEquals(listOf("shared", "skills", "memory"), SharedFolderRegistry.entries.map { it.id })
    }

    @Test fun pathsAndAccessMatchEachFolder() {
        assertEquals(
            listOf("/var/senko/shared", "/var/senko/skills", "/var/senko/memory"),
            SharedFolderRegistry.entries.map { it.linuxPath },
        )
        assertEquals(listOf(true, false, false), SharedFolderRegistry.entries.map { it.writable })
    }

    @Test fun findReturnsTheEntryWithThatId() {
        for (entry in SharedFolderRegistry.entries) assertSame(entry, SharedFolderRegistry.find(entry.id))
    }

    @Test fun findIsNullForAnUnknownId() {
        assertNull(SharedFolderRegistry.find("downloads"))
        assertNull(SharedFolderRegistry.find(""))
    }
}
