package com.usesenko.app.ui.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** R5: the licenses screen's reading of the bundled notices, and its search. */
class LicenseTextTest {
    private val sample = """
        Open-source notices: Senko's Rust core

        - Sheets runs on GridCraft, with Senko's patches.
        - Docs runs on WordCraft.

        Crates linked into the apps
        ===========================

        adler2 2.0.1 (0BSD OR MIT OR Apache-2.0)
        Authors: Jonas Schievink
        License texts: 23f18e03dc49


        License texts
        =============

        ------------------------------------------------------------------------
        License text 23f18e03dc49
        ------------------------------------------------------------------------
        MIT License

        Permission is hereby granted, free of charge.
    """.trimIndent()

    @Test fun blocksSplitAtBlankLinesWithTheFilesTitlesAsHeadings() {
        val blocks = LicenseText.parse(sample)
        assertEquals(
            listOf(
                LicenseText.Block("Open-source notices: Senko's Rust core"),
                LicenseText.Block("- Sheets runs on GridCraft, with Senko's patches.\n- Docs runs on WordCraft."),
                LicenseText.Block("Crates linked into the apps", heading = true),
                LicenseText.Block("adler2 2.0.1 (0BSD OR MIT OR Apache-2.0)\nAuthors: Jonas Schievink\nLicense texts: 23f18e03dc49"),
                LicenseText.Block("License texts", heading = true),
                LicenseText.Block("License text 23f18e03dc49", heading = true),
                LicenseText.Block("MIT License"),
                LicenseText.Block("Permission is hereby granted, free of charge."),
            ),
            blocks,
        )
    }

    @Test fun searchFindsBlocksAndMarksEveryMatchIgnoringCase() {
        val blocks = LicenseText.parse(sample)
        assertEquals(listOf(1), LicenseText.matches(blocks, "gridcraft"))
        assertEquals(listOf(3, 5), LicenseText.matches(blocks, "23F18E03DC49"))
        assertEquals(emptyList<Int>(), LicenseText.matches(blocks, "  "))
        assertEquals(emptyList<Int>(), LicenseText.matches(blocks, "PhotoCraft"))
        assertEquals(listOf(0..2, 5..7), LicenseText.ranges("MIT, mit", "Mit"))
        assertEquals(emptyList<IntRange>(), LicenseText.ranges("MIT", ""))
    }

    /** The bundled file itself: every engine is named, its sections are headings, and nothing is lost. */
    @Test fun theBundledNoticesRead() {
        val file = File("src/main/assets/licenses/senko-core-licenses.txt")
        val text = file.readText()
        val blocks = LicenseText.parse(text)
        val headings = blocks.filter { it.heading }.map { it.text }
        for (section in listOf("Crates linked into the apps", "The Rust standard library", "Fonts", "License texts")) {
            assertTrue("$section is a heading", section in headings)
        }
        assertTrue("each license text has its title", headings.count { it.startsWith("License text ") } > 50)
        for (engine in listOf("GridCraft", "WordCraft", "DeckCraft", "FilmCraft", "PhotoCraft")) {
            assertTrue("$engine is found", LicenseText.matches(blocks, engine).isNotEmpty())
        }
        // Every line of the file with words on it is in a block (only blank lines and the title rules go).
        val kept = blocks.flatMap { b -> b.text.lines() }.map { it.trim() }.toHashSet()
        val missing = text.lines().map { it.trim() }.filter { it.isNotEmpty() && !it.all { c -> c == '=' || c == '-' } && it !in kept }
        assertEquals(emptyList<String>(), missing)
    }
}
