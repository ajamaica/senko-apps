package com.usesenko.app.logging

import java.io.File

/** The app's own source, read by the tests that pin what a log call may interpolate. */
internal object LogSources {
    private val root = File("src/main/java/com/usesenko/app")

    fun text(path: String): String = File(root, path).also { check(it.isFile) { "No source at ${it.path}" } }.readText()

    /** The lines of [path] that call a logger, by the logger names this app uses. */
    fun logLines(path: String): List<String> = text(path).lines().filter { line ->
        listOf("AppLogger.", "Log.d(", "Log.i(", "Log.w(", "Log.e(", "trace(", "info(", "warn(", "log(").any { it in line }
    }
}
