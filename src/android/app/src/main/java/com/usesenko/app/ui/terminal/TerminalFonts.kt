package com.usesenko.app.ui.terminal

import android.content.Context
import android.graphics.Typeface
import android.util.Log
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.core.content.res.ResourcesCompat
import com.usesenko.app.R
import java.util.concurrent.ConcurrentHashMap

private const val TAG = "TerminalFonts"

// The terminal grid needs identical glyph widths on every device, so the font ships with the app.
val JetBrainsMonoFontFamily: FontFamily = FontFamily(
    Font(R.font.jetbrains_mono_regular, FontWeight.Normal),
    Font(R.font.jetbrains_mono_bold, FontWeight.Bold),
)

private val loadedFaces = ConcurrentHashMap<Boolean, Typeface>()

/** The loaded value, or [fallback] when loading gives nothing or a resource cannot be read. */
internal fun <T : Any> fontOrFallback(fallback: () -> T, load: () -> T?): T =
    try {
        load() ?: fallback().also { Log.w(TAG, "Bundled font came back empty") }
    } catch (failure: RuntimeException) {
        Log.w(TAG, "Bundled font failed to load: ${failure.javaClass.simpleName}")
        fallback()
    }

private fun jetBrainsMonoTypeface(context: Context, bold: Boolean): Typeface =
    loadedFaces.computeIfAbsent(bold) { wantsBold ->
        val appContext = context.applicationContext
        fontOrFallback(
            fallback = { Typeface.create(Typeface.MONOSPACE, if (wantsBold) Typeface.BOLD else Typeface.NORMAL) },
            load = {
                val font = if (wantsBold) R.font.jetbrains_mono_bold else R.font.jetbrains_mono_regular
                ResourcesCompat.getFont(appContext, font)
            },
        )
    }

/** The bundled face for code that draws with `Paint` outside Compose text. */
@Composable
fun rememberJetBrainsMonoTypeface(bold: Boolean = false): Typeface {
    val context = LocalContext.current
    return remember(context, bold) { jetBrainsMonoTypeface(context, bold) }
}
