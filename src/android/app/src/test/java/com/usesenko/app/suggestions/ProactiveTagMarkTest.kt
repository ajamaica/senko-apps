package com.usesenko.app.suggestions

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Icons are decorative and absent from semantics, so the rule is pinned on the source. */
class ProactiveTagMarkTest {
    private val source = File("src/main/java/com/usesenko/app/ui/components/ProactiveTag.kt").readText()

    @Test fun theTagUsesTheSenkoMarkAndNeverASparkle() {
        assertFalse(source.contains("AutoAwesome"))
        assertTrue(source.contains("R.drawable.senko_mark"))
    }
}
