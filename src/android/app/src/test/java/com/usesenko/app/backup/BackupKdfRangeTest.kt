package com.usesenko.app.backup

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * The key derivation's work factor comes from the package: both exporters write 600,000 iterations. A count far
 * below (no protection) or far above (minutes of work before any check) is refused before deriving anything.
 */
class BackupKdfRangeTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun packageWith(iterations: Int): File = tmp.newFolder().also { root ->
        File(root, "manifest.json").writeText(
            """{"format":"senkobak/1","encryption":{"scheme":"senkobak-enc/1","kdf":{"alg":"pbkdf2-hmac-sha256","salt":"AAECAwQFBgcICQoLDA0ODw==","iterations":$iterations},"verifier":"AAAAAAAAAAAAAAAAAAAAAA=="}}"""
        )
    }

    @Test fun aWorkFactorOutsideTheRangeIsRefusedAsUnreadable() {
        for (iterations in listOf(1, 1000, 99_999, 10_000_001, Int.MAX_VALUE)) {
            try {
                BackupPackageReader(packageWith(iterations)).unlock("made-up"); fail("$iterations accepted")
            } catch (error: BackupException) {
                assertEquals("The backup's manifest could not be read.", error.message)
            }
        }
    }

    @Test fun theRangeIsWideAroundWhatTheExportersWrite() {
        assertEquals(100_000..10_000_000, BackupCrypto.ACCEPTED_ITERATIONS)
        assert(BackupCrypto.PBKDF2_ITERATIONS in BackupCrypto.ACCEPTED_ITERATIONS)
    }
}

class BackupIntegrityMessageTest {
    @Test fun anIntegrityFailureNamesTheFirstThreePathsAndTheCount() {
        val failed = (1..5000).map { "blobs/aa/made-up-$it" }
        assertEquals("Integrity check failed for 5000 file(s): blobs/aa/made-up-1, blobs/aa/made-up-2, blobs/aa/made-up-3, …",
            BackupImporter.integrityFailure(failed))
        assertEquals("Integrity check failed for 2 file(s): a, b", BackupImporter.integrityFailure(listOf("a", "b")))
    }
}
