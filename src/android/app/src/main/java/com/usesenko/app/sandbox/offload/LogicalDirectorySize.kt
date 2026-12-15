package com.usesenko.app.sandbox.offload

import java.io.File
import java.util.ArrayDeque

/** Count logical file bytes, visiting aliases but never revisiting an active ancestor. */
internal object LogicalDirectorySize {
    private data class Step(val file: File? = null, val leaving: String? = null)

    fun bytes(root: File): Long {
        val pending = ArrayDeque<Step>()
        val ancestors = HashSet<String>()
        pending.addLast(Step(file = root))
        var total = 0L
        while (pending.isNotEmpty()) {
            val next = pending.removeLast()
            if (next.leaving != null) {
                ancestors.remove(next.leaving)
                continue
            }
            val file = requireNotNull(next.file)
            if (file.isFile) {
                total += file.length()
            } else if (file.isDirectory) {
                val identity = file.canonicalPath
                if (!ancestors.add(identity)) continue
                pending.addLast(Step(leaving = identity))
                for (child in file.listFiles().orEmpty()) pending.addLast(Step(file = child))
            }
        }
        return total
    }
}
