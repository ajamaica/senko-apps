package com.usesenko.app.sandbox

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.file.Files

/** Uses the app UID, real JNI/store and disposable files; no guest process or live store. */
@RunWith(AndroidJUnit4::class)
class NativeFileCheckoutTest {
    @Test fun existing_base_file_can_be_checked_out_edited_and_reopened() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val root = Files.createTempDirectory(context.cacheDir.toPath(), "native-checkout-test-").toFile()
        val seed = File(root, "seed").also { check(it.mkdir()) }
        val native = File(root, "native").also { check(it.mkdir()) }
        val storage = File(root, "store")
        File(seed, "value").writeText("original")
        fun view() = RustRuntimeFiles(seed.path, storage.path, native.path, legacyAndroid = true)
        try {
            view().use { files ->
                val checkout = files.path("/value", true)
                assertEquals("original", checkout.readText())
                checkout.writeText("changed")
                files.commit()
            }
            view().use { files ->
                val checkout = files.path("/value", true)
                assertEquals("changed", checkout.readText())
                // A recreated host file must not inherit the removed inode's identity.
                assertTrue(checkout.delete())
                checkout.writeText("replacement")
                files.commit()
            }
            view().use { files ->
                assertEquals("replacement", files.path("/value").readText())
            }
            assertEquals("original", File(seed, "value").readText())
            assertTrue(native.listFiles().orEmpty().isEmpty())
        } finally {
            assertTrue(root.deleteRecursively())
        }
    }
}
