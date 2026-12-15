package com.usesenko.app.code

import com.usesenko.app.code.ui.CodeEditorFont
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Phase 2 Task 12 rules that need no device: the editor's font stays between 12 and 28 whatever the font scale and the
 * pinch zoom, and Code's sources never use the generic sparkles symbol (Senko features use the ember Senko mark; also
 * checked by scripts/office/office_strings.py check). Device side: androidTest code/CodeNativeTest.kt.
 */
class CodeAccessibilityTest {
    @Test
    fun editorFontStaysBetween12And28() {
        assertEquals(14f, CodeEditorFont.size(fontScale = 1f, zoom = 1f), 0.001f)
        assertEquals(28f, CodeEditorFont.size(fontScale = 2f, zoom = 1f), 0.001f)
        assertEquals(12f, CodeEditorFont.size(fontScale = 0.85f, zoom = 0.5f), 0.001f)
        assertEquals(21f, CodeEditorFont.size(fontScale = 1.5f, zoom = 1f), 0.001f)
        // A pinch to 40 at font scale 1 keeps the zoom that gives 28.
        assertEquals(2f, CodeEditorFont.zoom(size = 40f, fontScale = 1f), 0.001f)
        assertEquals(28f, CodeEditorFont.size(1f, CodeEditorFont.zoom(40f, 1f)), 0.001f)
    }

    @Test
    fun noSparklesSymbol() {
        // Unit tests run in the app module's folder.
        val code = File("src/main/java/com/usesenko/app/code")
        assertTrue("Code's sources are at ${code.absolutePath}", code.isDirectory)
        val found = code.walkTopDown().filter { it.isFile && it.extension in setOf("kt", "java") }
            .filter { file -> file.readText().let { "sparkles" in it || "AutoAwesome" in it } }
            .map { it.name }.toList()
        assertEquals("use the ember Senko mark", emptyList<String>(), found)
    }
}
