package com.usesenko.app.ui.chat.blocks.artifact

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import java.io.File

/** Shared fixtures: src/shared/blocks/artifact/fixtures (iOS: ArtifactBlockTests). */
class ArtifactBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/artifact/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    @Test fun fixtureCases() {
        val cases = JSONObject(fixture("cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val b = ArtifactBlock.parse(c.getString("body"))
            val e = c.optJSONObject("expect")
            if (e == null) { assertNull(name, b); continue }
            requireNotNull(b) { name }
            assertEquals(name, e.getString("title"), b.title)
            assertEquals(name, if (e.isNull("description")) null else e.getString("description"), b.description)
            assertEquals(name, e.getString("kind"), b.kind.wire)
            assertEquals(name, e.getString("subtitle"), b.subtitle)
            assertEquals(name, e.getString("open"), b.openUrl)
        }
    }

    @Test fun cardHeight() {
        val b = ArtifactBlock.parse("""{"title":"T","path":"/var/senko/workspace/a.html"}""")!!
        assertEquals(12 + 48 + 16, ArtifactCardModel.cardHeightDp(b))
        assertEquals(12 + 48 + 16 + 36, ArtifactCardModel.cardHeightDp(b.copy(description = "d")))
    }

    @Test fun registered() {
        assertSame(ArtifactBlockRenderer, RichBlockRegistry.renderer("Artifact"))
    }
}
