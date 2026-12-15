package com.usesenko.app.code.core

import android.content.Context
import androidx.compose.ui.graphics.Color
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer

/**
 * The editor's colours: each engine scope's from `src/shared/code/ui/syntax-palette.json` (copied into the app's assets
 * as `code/syntax-palette.json` by the build, light and dark, keys = the engine's scope names), plus the editor surface
 * the palette was measured against (docs/design/code-proposal: `--editor`, `--curline`, `--gutter`, `--select`). A scope
 * with no entry of its own takes its nearest parent's (`keyword.control.loop` → `keyword.control` → `keyword`), else the
 * ink. iOS twin: Code/Core/CodeSyntaxPalette.swift.
 */
class CodeSyntaxPalette(json: String?) {
    /** One colour in both themes. */
    data class Shade(val light: Color, val dark: Color) {
        fun of(dark: Boolean) = if (dark) this.dark else light
    }

    val text = Shade(rgb(0x332F27), rgb(0xF2EADF))
    val background = Shade(rgb(0xFFFCF6), rgb(0x201E1A))
    val currentLine = Shade(rgb(0xF5EEE2), rgb(0x2A2721))
    val gutter = Shade(rgb(0x7A6F5E), rgb(0x9A8F7D))
    val caret = Shade(rgb(0xAA421D), rgb(0xFFAB7D))
    val selection = Shade(Color(0.67f, 0.26f, 0.11f, 0.24f), Color(1f, 0.67f, 0.49f, 0.30f))
    val secondarySelection = Shade(Color(0.67f, 0.26f, 0.11f, 0.16f), Color(1f, 0.67f, 0.49f, 0.20f))

    private val colors: Map<String, Shade>
    private val resolved = HashMap<String, Shade>()

    init {
        val themes = json?.let {
            runCatching { codeJson.decodeFromString(MapSerializer(String.serializer(), MapSerializer(String.serializer(), String.serializer())), it) }
                .getOrNull()
        }.orEmpty()
        val light = themes["light"].orEmpty()
        val dark = themes["dark"].orEmpty()
        colors = (light.keys + dark.keys).mapNotNull { scope ->
            val lightHex = (light[scope] ?: dark[scope])?.let(::hex) ?: return@mapNotNull null
            val darkHex = (dark[scope] ?: light[scope])?.let(::hex) ?: return@mapNotNull null
            scope to Shade(rgb(lightHex), rgb(darkHex))
        }.toMap()
    }

    /** The colour of [scope] (an engine scope name), or the ink. */
    fun color(scope: String): Shade = synchronized(resolved) { resolved.getOrPut(scope) { lookup(scope) } }

    private fun lookup(scope: String): Shade {
        var name = scope
        while (true) {
            colors[name]?.let { return it }
            val dot = name.lastIndexOf('.')
            if (dot < 0) return text
            name = name.substring(0, dot)
        }
    }

    companion object {
        const val ASSET = "code/syntax-palette.json"

        @Volatile private var instance: CodeSyntaxPalette? = null

        /** The app's palette, read once from its assets. */
        fun shared(context: Context): CodeSyntaxPalette = instance ?: synchronized(this) {
            instance ?: CodeSyntaxPalette(
                runCatching { context.applicationContext.assets.open(ASSET).use { it.readBytes().toString(Charsets.UTF_8) } }.getOrNull(),
            ).also { instance = it }
        }

        private fun hex(text: String): Int? {
            val digits = text.removePrefix("#")
            return if (digits.length == 6) digits.toIntOrNull(16) else null
        }

        private fun rgb(hex: Int) = Color(0xFF000000.toInt() or hex)
    }
}
