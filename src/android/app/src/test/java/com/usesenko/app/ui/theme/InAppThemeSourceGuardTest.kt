package com.usesenko.app.ui.theme

import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * The app has its own Light / Dark / System choice, so UI code reads the resolved theme
 * (ChatColors.isDark) rather than asking the system. Only the theme root may ask.
 */
class InAppThemeSourceGuardTest {

    private val sourceRoot = File("src/main/java/com/usesenko/app")
    private val allowedFiles = setOf("MainActivity.kt", "SenkoTheme.kt")
    private val systemCall = "isSystemInDarkTheme"

    @Test
    fun `only the theme root asks the system for dark mode`() {
        assertTrue(
            "source root not found from ${File("").absolutePath}; run from the app module",
            sourceRoot.isDirectory,
        )

        val offenders = sourceRoot.walkTopDown()
            .filter { it.isFile && it.extension == "kt" && it.name !in allowedFiles }
            .flatMap { file ->
                file.readLines().asSequence().mapIndexedNotNull { index, line ->
                    val code = line.substringBefore("//").substringBefore("/*")
                    if (systemCall in code) "${file.path}:${index + 1}: ${line.trim()}" else null
                }
            }
            .toList()

        assertTrue(
            "Use ChatColors.isDark instead of $systemCall in:\n" + offenders.joinToString("\n"),
            offenders.isEmpty(),
        )
    }
}
