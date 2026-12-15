package com.usesenko.app.providers

import com.usesenko.app.office.core.DocsFolder
import com.usesenko.app.sandbox.offload.FdFolder
import java.io.File
import java.io.IOException

/** Remove entries through pinned directories; never traverse a link's target. */
internal object DocumentDeletion {
    fun remove(base: File, relative: String) {
        val parent = relative.substringBeforeLast('/', "")
        val name = relative.substringAfterLast('/')
        val folder = FdFolder.openBelow(base, parent, create = false)
            ?: throw IOException("Document parent is no longer a directory")
        folder.use {
            when (it.kind(name)) {
                null -> return
                DocsFolder.Kind.DIRECTORY -> {
                    val child = FdFolder.openBelow(base, relative, create = false)
                        ?: throw IOException("Document directory changed during deletion")
                    child.use { directory ->
                        for (entry in directory.list()) remove(base, "$relative/$entry")
                    }
                }
                else -> Unit // Includes links: unlink the entry, never its target.
            }
            it.delete(name)
        }
    }
}
