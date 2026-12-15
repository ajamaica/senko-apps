package com.usesenko.app.ui.chat.blocks.recipe

/** Display logic of the recipe card, kept free of Compose so it is JVM-testable (iOS: RecipeCardModel). */
object RecipeCardModel {
    /** 12 vertical padding + 40 header + 20 counts, plus 44 for the next-step line when there are steps. */
    fun cardHeightDp(block: RecipeBlock): Int = 12 + 40 + 20 + (if (block.steps.isNotEmpty()) 44 else 0)

    fun nextStep(count: Int, done: (Int) -> Boolean): Int? = (0 until count).firstOrNull { !done(it) }
}
