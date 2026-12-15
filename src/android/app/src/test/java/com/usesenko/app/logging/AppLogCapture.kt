package com.usesenko.app.logging

import java.io.File
import java.nio.file.Files

/**
 * Points the app's logger at a folder of the test, without its stdout and
 * logcat capture, and gives back every line it wrote there.
 */
internal object AppLogCapture {
    private val type = AppLogger::class.java
    private fun field(name: String) = type.getDeclaredField(name).apply { isAccessible = true }

    fun <T> during(work: () -> T): Pair<T, List<String>> {
        val folder: File = Files.createTempDirectory("made-up-logs").toFile()
        field("directory").set(null, folder)
        field("enabled").set(null, true)
        try {
            val result = work()
            return result to folder.listFiles().orEmpty().flatMap { it.readLines() }
        } finally {
            field("enabled").set(null, false)
            type.getDeclaredMethod("closeWriter").apply { isAccessible = true }.invoke(AppLogger)
            field("directory").set(null, null)
            folder.deleteRecursively()
        }
    }
}
