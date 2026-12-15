package com.usesenko.app.ui.chat

/**
 * max_tokens for a request: the output cap, and no more than the window has
 * left after the prompt and an eighth of it more — the prompt count is the
 * previous call's report or a character estimate, so it runs low — but at
 * least [ChatViewModel.MIN_MAX_TOKENS], unless the cap itself is smaller.
 * Mirrors iOS `OutputTokenBudget`.
 */
internal object OutputTokenBudget {
    /** [input] is called only when the window is known (above 0). */
    fun maxTokens(cap: Int, window: Int, input: () -> Int): Int {
        if (window <= 0) return cap
        val prompt = input()
        val remaining = window - prompt - prompt / 8
        return minOf(cap, maxOf(remaining, minOf(ChatViewModel.MIN_MAX_TOKENS, cap)))
    }
}
