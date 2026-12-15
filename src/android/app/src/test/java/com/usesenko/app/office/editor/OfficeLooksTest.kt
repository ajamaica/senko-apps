package com.usesenko.app.office.editor

import org.junit.Assert.assertEquals
import org.junit.Test

/** The chrome's font names (looked up lowercase, else by kind) and an inserted picture's width. */
class OfficeLooksTest {
    @Test fun namesAreLookedUpLowercase() {
        assertEquals("courier new", OfficeLooks.systemName("Courier New"))
        assertEquals("times new roman", OfficeLooks.systemName(" Times New Roman "))
    }

    @Test fun unknownFontsFallBackToTheirKind() {
        for (serif in listOf("Georgia", "Times New Roman", "Cambria", "Garamond", "Book Antiqua")) {
            assertEquals(serif, "serif", OfficeLooks.fallback(serif))
        }
        for (mono in listOf("Courier New", "Courier", "Consolas", "Menlo", "Lucida Console", "Roboto Mono")) {
            assertEquals(mono, "monospace", OfficeLooks.fallback(mono))
        }
        for (sans in listOf("Aptos", "Calibri", "Arial", "Helvetica Neue", "Avenir Next", "Verdana", "Microsoft Sans Serif", "")) {
            assertEquals(sans, "sans-serif", OfficeLooks.fallback(sans))
        }
    }

    /** SPEC.md "Image insertion": 96 dpi, at most the page's text width (6.5 in). */
    @Test fun anInsertedPictureIsItsSizeAt96DpiUpToThePageWidth() {
        assertEquals(150.0, OfficeLooks.pictureWidth(200), 0.001)
        assertEquals(468.0, OfficeLooks.pictureWidth(1200), 0.001)
        assertEquals(0.75, OfficeLooks.pictureWidth(0), 0.001)
    }
}
