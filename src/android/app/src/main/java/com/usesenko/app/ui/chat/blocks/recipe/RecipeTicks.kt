package com.usesenko.app.ui.chat.blocks.recipe

import android.content.Context
import androidx.compose.runtime.mutableStateMapOf
import com.usesenko.app.ui.chat.blocks.checklist.ChecklistTickStore
import com.usesenko.app.ui.chat.blocks.checklist.JsonChecklistTickStore
import com.usesenko.app.ui.chat.blocks.checklist.StringStore

/** Tick state of one recipe card (local only). Contract: src/shared/blocks/recipe/README.md ("Ticking"). */
class RecipeTickModel(private val block: RecipeBlock, private val body: String, private val store: ChecklistTickStore) {
    private val ticks = mutableStateMapOf<Int, Boolean>().apply { putAll(store.overrides(body)) }

    fun ingredientDone(i: Int): Boolean = ticks[i] ?: false
    fun stepDone(j: Int): Boolean = ticks[RecipeBlock.STEP_TICK_BASE + j] ?: false

    fun toggleIngredient(i: Int) { if (i in block.ingredients.indices) toggle(i) }
    fun toggleStep(j: Int) { if (j in block.steps.indices) toggle(RecipeBlock.STEP_TICK_BASE + j) }

    private fun toggle(index: Int) {
        val value = !(ticks[index] ?: false)
        ticks[index] = value
        store.set(body, index, value)
    }

    val doneSteps: Int get() = block.steps.indices.count(::stepDone)

    /** Index of the first unticked step, or null when every step is done (or there are none). */
    val nextStep: Int? get() = RecipeCardModel.nextStep(block.steps.size, ::stepDone)
}

/** Recipe tick store: the checklist store format in its own preferences (contract "Ticking"). */
object RecipeTicks {
    private const val PREFS = "senko_recipe_ticks"
    private const val KEY = "ticks_v1"

    @Volatile private var instance: ChecklistTickStore? = null

    fun get(context: Context): ChecklistTickStore = instance ?: synchronized(this) {
        instance ?: run {
            val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            JsonChecklistTickStore(object : StringStore {
                override fun read(): String? = prefs.getString(KEY, null)
                override fun write(value: String) { prefs.edit().putString(KEY, value).apply() }
            })
        }.also { instance = it }
    }
}
