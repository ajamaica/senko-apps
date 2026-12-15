package com.usesenko.app.backup

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** What a package's JSON may hold before it is parsed: records up to 8 MiB, nesting up to 64. Made-up data. */
class BackupJsonDepthTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun nested(depth: Int) = "[".repeat(depth) + "]".repeat(depth)

    @Test fun nestingIsCountedOutsideStringsOnly() {
        assertTrue(BackupRestoreLimits.nestingWithin(nested(64), 64))
        assertFalse(BackupRestoreLimits.nestingWithin(nested(65), 64))
        assertTrue(BackupRestoreLimits.nestingWithin("{\"a\":\"" + "[".repeat(500) + "\\\"{\"}", 64))
        assertFalse(BackupRestoreLimits.nestingWithin("{\"a\":\"\\\\\"" + nested(70) + "}", 64))
    }

    @Test fun closingBracketsBeforeAnyOpenOneDoNotBuyExtraDepth() {
        assertFalse(BackupRestoreLimits.nestingWithin("]]]]]" + nested(65), 64))
        assertTrue(BackupRestoreLimits.nestingWithin("]]]]]" + nested(64), 64))
    }

    @Test fun aManifestNestedTooDeepIsRefusedAsUnreadable() {
        val root = tmp.newFolder()
        File(root, "manifest.json").writeText("{\"format\":\"${BackupFormat.CURRENT}\",\"x\":${nested(100_000)}}")
        try {
            BackupPackageReader(root).readManifest(); fail("expected a refusal")
        } catch (error: BackupException) {
            assertEquals("The backup's manifest could not be read.", error.message)
        }
    }

    @Test fun aRecordLongerThanTheCapIsSkipped() {
        val file = tmp.newFile().apply { writeText("{}\n" + "x".repeat(BackupRestoreLimits.MAX_RECORD_BYTES + 1) + "\n{}") }
        assertEquals(listOf("{}", null, "{}"), BackupRestoreLimits.lines(file).toList())
    }

    @Test fun aRecordOrDocumentNestedTooDeepIsNotParsed() {
        assertEquals(null, BackupRestoreLimits.parsable(nested(65)))
        assertEquals("{\"d\":[1]}", BackupRestoreLimits.parsable("{\"d\":[1]}"))
    }
}
