package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.model.ThinkingLevel

/** Thinking levels the composer picker offers for a model. */
internal object ThinkingLevelMenu {

    /** Used when neither an entry nor a resolved model says otherwise. */
    val DEFAULT_CEILING = ThinkingLevel.XHIGH

    /**
     * Every level up to [ceiling], without OFF: there is no "Off" capsule;
     * tapping the selected level turns thinking off (iOS availableThinkingLevels).
     */
    fun offered(ceiling: ThinkingLevel): List<ThinkingLevel> =
        ThinkingLevel.entries.filter { it != ThinkingLevel.OFF && it.rank <= ceiling.rank }

    /** The ceiling: the pinned entry's (honours user overrides), else the model's, else [DEFAULT_CEILING]. */
    fun ceiling(entryCeiling: ThinkingLevel?, modelCeiling: ThinkingLevel?): ThinkingLevel =
        entryCeiling ?: modelCeiling ?: DEFAULT_CEILING
}
