package com.usesenko.app.ui.markdown

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.ui.chat.composing
import com.usesenko.app.ui.chat.text.KatexRenderPolicy
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Test

class FormulaLoadTest {
    private class Formula {
        var key by mutableStateOf("a")
        val cached = HashMap<String, String>()
        val renders = ArrayList<String>()
        val answers = HashMap<String, CompletableDeferred<String?>>()
        val phases = ArrayList<FormulaPhase<String>>()

        fun answer(key: String) = answers.getOrPut(key) { CompletableDeferred() }
    }

    private fun load(formula: Formula, test: com.usesenko.app.ui.chat.ComposeRuntimeHarness.() -> Unit) = composing({
        val current = formula.key
        val load = rememberFormulaLoad(
            key = current,
            peek = { formula.cached[current] },
            render = {
                formula.renders += current
                formula.answer(current).await()
            },
        )
        formula.phases += load.phase
    }, test)

    @Test
    fun `a cached formula is ready in its first composition and never renders`() {
        val formula = Formula().apply { cached["a"] = "image-a" }
        load(formula) {
            assertEquals(FormulaPhase.Ready("image-a"), formula.phases.first())
            assertEquals(emptyList<String>(), formula.renders)
        }
    }

    @Test
    fun `a miss loads, then shows the render`() {
        val formula = Formula()
        load(formula) {
            assertEquals(FormulaPhase.Loading, formula.phases.first())
            formula.answer("a").complete("image-a")
            recompose()
            assertEquals(FormulaPhase.Ready("image-a"), formula.phases.last())
        }
    }

    @Test
    fun `a failed render shows the failure`() {
        val formula = Formula()
        load(formula) {
            formula.answer("a").complete(null)
            recompose()
            assertEquals(FormulaPhase.Failed, formula.phases.last())
        }
    }

    @Test
    fun `a changed formula renders again and never shows the previous image`() {
        val formula = Formula()
        load(formula) {
            formula.answer("a").complete("image-a")
            recompose()

            formula.key = "b"
            val before = formula.phases.size
            recompose()
            assertEquals(FormulaPhase.Loading, formula.phases[before])
            assertEquals(listOf("a", "b"), formula.renders)

            formula.answer("b").complete("image-b")
            recompose()
            assertEquals(FormulaPhase.Ready("image-b"), formula.phases.last())
        }
    }

    @Test
    fun `a late answer for the previous formula is dropped`() {
        val formula = Formula()
        load(formula) {
            formula.key = "b"
            recompose()
            formula.answer("a").complete("image-a")
            recompose()
            assertEquals(FormulaPhase.Loading, formula.phases.last())
        }
    }

    @Test
    fun `the preview key is the chat key at the preview's font size`() {
        assertEquals(
            KatexRenderPolicy.cacheKey("x", displayMode = false, isDark = true, fontSizePx = 16),
            KaTeXRendererCache.cacheKey("x", displayMode = false, isDark = true),
        )
    }
}
