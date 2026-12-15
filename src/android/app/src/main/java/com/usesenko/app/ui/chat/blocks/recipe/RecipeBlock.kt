package com.usesenko.app.ui.chat.blocks.recipe

import com.usesenko.app.ui.chat.blocks.agenda.blockVersionIsV1
import com.usesenko.app.ui.chat.blocks.lenientList
import com.usesenko.app.ui.chat.blocks.strictJsonObject
import com.usesenko.app.ui.chat.blocks.track.TrackBlock
import com.usesenko.app.ui.chat.blocks.trimmedTruncated

/** Parsed ```recipe block (model-authored, untrusted). Contract and limits: src/shared/blocks/recipe/README.md. */
data class RecipeBlock(
    val title: String,
    val servings: String?,
    val time: String?,
    val ingredients: List<String>,
    val steps: List<String>,
    val sourceUrl: String?,
) {
    /** `servings · time`, or whichever is known. */
    val meta: String? get() = listOfNotNull(servings, time).joinToString(" · ").ifEmpty { null }

    companion object {
        const val LANGUAGE = "recipe"
        const val MAX_BYTES = 16384
        const val MAX_TITLE = 80
        const val MAX_META = 40
        const val MAX_INGREDIENTS = 40
        const val MAX_INGREDIENT = 120
        const val MAX_STEPS = 30
        const val MAX_STEP = 500
        /** Tick index of step `j` is `STEP_TICK_BASE + j`; ingredient `i` is `i`. */
        const val STEP_TICK_BASE = 1000

        fun parse(text: String): RecipeBlock? {
            val o = strictJsonObject(text, MAX_BYTES) ?: return null
            if (!blockVersionIsV1(o)) return null
            val title = (o.opt("title") as? String)?.trimmedTruncated(MAX_TITLE) ?: return null
            val ingredients = o.optJSONArray("ingredients").lenientList(MAX_INGREDIENTS) { (it as? String)?.trimmedTruncated(MAX_INGREDIENT) }
            val steps = o.optJSONArray("steps").lenientList(MAX_STEPS) { (it as? String)?.trimmedTruncated(MAX_STEP) }
            if (ingredients.isEmpty() && steps.isEmpty()) return null
            return RecipeBlock(
                title = title,
                servings = (o.opt("servings") as? String)?.trimmedTruncated(MAX_META),
                time = (o.opt("time") as? String)?.trimmedTruncated(MAX_META),
                ingredients = ingredients,
                steps = steps,
                sourceUrl = TrackBlock.safeUrl(o.opt("source_url") as? String),
            )
        }
    }
}
