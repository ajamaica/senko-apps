package com.usesenko.app.ui.sandbox

import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/** Ordinary ZIP fixture; no office document parsing. */
internal fun previewArchiveFixture(file: File, names: List<String>) {
    ZipOutputStream(file.outputStream()).use { output ->
        for (name in names) {
            output.putNextEntry(ZipEntry(name))
            if (!name.endsWith('/')) output.write("data".toByteArray())
            output.closeEntry()
        }
    }
}
