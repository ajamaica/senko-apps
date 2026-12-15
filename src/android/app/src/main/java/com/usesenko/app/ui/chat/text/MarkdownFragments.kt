package com.usesenko.app.ui.chat.text

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry

/**
 * Cuts a reply into the fragments the chat list shows as separate rows, so a growing reply only
 * reflows its last row and the rows above keep their scroll position.
 */
internal object MarkdownFragments {

    /**
     * Fragments at blank lines outside ``` fences; a fence (opening line to closing line) is a fragment
     * of its own. Blank separators are dropped and each fragment loses its trailing newlines, so joining
     * with "\n" restores the text up to the dropped blank lines. `~~~` is not treated as a fence here.
     */
    fun split(content: String): List<String> {
        if (content.isEmpty()) return emptyList()
        val fragments = ArrayList<String>()
        val current = StringBuilder()
        fun close() {
            if (current.isEmpty()) return
            fragments += current.toString().trimEnd('\n')
            current.setLength(0)
        }
        var inFence = false
        for (line in RichBlockRegistry.repairFences(content).lines()) {
            val fenceLine = line.trimStart().startsWith("```")
            when {
                fenceLine && !inFence -> { close(); current.append(line).append('\n'); inFence = true }
                fenceLine -> { current.append(line).append('\n'); inFence = false; close() }
                inFence -> current.append(line).append('\n')
                line.isBlank() -> close()
                else -> current.append(line).append('\n')
            }
        }
        close()
        return fragments
    }

    /** A fragment whose first non-blank line opens a ``` fence. */
    fun isFence(fragment: String): Boolean =
        fragment.lineSequence().firstOrNull { it.isNotBlank() }?.trimStart()?.startsWith("```") == true

    /**
     * Joins neighbouring prose fragments back together (with "\n\n", so they parse the same) up to
     * [maxChars] per row, to keep a long finished reply to a handful of list rows. Fences always stay
     * alone; a single fragment longer than [maxChars] still gets its own row. For finished replies only:
     * the live tail keeps its fine-grained fragments.
     */
    fun coalesce(fragments: List<String>, maxChars: Int = 2000): List<String> {
        if (fragments.size <= 1) return fragments
        val rows = ArrayList<String>(fragments.size)
        val pending = StringBuilder()
        fun flush() {
            if (pending.isEmpty()) return
            rows += pending.toString()
            pending.setLength(0)
        }
        for (fragment in fragments) {
            if (isFence(fragment)) {
                flush()
                rows += fragment
                continue
            }
            if (pending.isNotEmpty() && pending.length + 2 + fragment.length > maxChars) flush()
            if (pending.isNotEmpty()) pending.append("\n\n")
            pending.append(fragment)
        }
        flush()
        return rows
    }
}
