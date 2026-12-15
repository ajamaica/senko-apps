package com.usesenko.app.ui.chat.blocks.recipe

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import java.io.File

/** Shared fixtures: src/shared/blocks/recipe/fixtures (iOS: RecipeBlockTests). */
class RecipeBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/recipe/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    private fun JSONArray.strings(): List<String> = (0 until length()).map { getString(it) }
    private fun JSONObject.str(key: String): String? = if (isNull(key)) null else getString(key)

    @Test fun fixtureCases() {
        val cases = JSONObject(fixture("cases.json")).getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val name = c.getString("name")
            val b = RecipeBlock.parse(c.getString("body"))
            val e = c.optJSONObject("expect")
            if (e == null) { assertNull(name, b); continue }
            requireNotNull(b) { name }
            assertEquals(name, e.getString("title"), b.title)
            assertEquals(name, e.str("servings"), b.servings)
            assertEquals(name, e.str("time"), b.time)
            assertEquals(name, e.str("source_url"), b.sourceUrl)
            assertEquals(name, e.getJSONArray("ingredients").strings(), b.ingredients)
            assertEquals(name, e.getJSONArray("steps").strings(), b.steps)
        }
    }

    @Test fun metaAndNextStep() {
        val b = RecipeBlock.parse("""{"title":"T","time":"5 min","steps":["a","b","c"]}""")!!
        assertEquals("5 min", b.meta)
        assertEquals(0, RecipeCardModel.nextStep(3) { false })
        assertEquals(2, RecipeCardModel.nextStep(3) { it < 2 })
        assertNull(RecipeCardModel.nextStep(3) { true })
        assertEquals(12 + 40 + 20 + 44, RecipeCardModel.cardHeightDp(b))
        assertEquals(12 + 40 + 20, RecipeCardModel.cardHeightDp(b.copy(steps = emptyList(), ingredients = listOf("x"))))
    }

    @Test fun registered() {
        assertSame(RecipeBlockRenderer, RichBlockRegistry.renderer("recipe"))
    }
}
