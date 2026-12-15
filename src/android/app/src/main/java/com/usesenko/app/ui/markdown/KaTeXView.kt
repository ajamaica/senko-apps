package com.usesenko.app.ui.markdown

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.ui.chat.KatexRenderResult
import com.usesenko.app.ui.chat.KatexWebViewPool
import com.usesenko.app.ui.chat.text.KatexRenderPolicy
import com.usesenko.app.ui.theme.ChatColors
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import com.usesenko.app.ui.direction.KeepLtr

/** Fixed, so preview formulas match the 16sp text around them at any system font scale. */
private const val PREVIEW_FONT_PX = 16

/** The preview's view of the chat's formula cache in [KatexWebViewPool]. */
object KaTeXRendererCache {

    fun cacheKey(latex: String, displayMode: Boolean, isDark: Boolean): String =
        KatexRenderPolicy.cacheKey(latex, displayMode, isDark, PREVIEW_FONT_PX)

    fun evictAll() = KatexWebViewPool.evictAll()
}

/** A formula on its own line. */
@Composable
fun MathBlockView(latex: String, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().padding(vertical = 4.dp), contentAlignment = Alignment.Center) {
        KaTeXRenderView(latex, displayMode = true)
    }
}

/** [latex] as an image; its source in monospace if KaTeX fails. */
@Composable
fun KaTeXRenderView(latex: String, displayMode: Boolean, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val isDark = ChatColors.isDark
    val load = rememberFormulaLoad(
        key = KaTeXRendererCache.cacheKey(latex, displayMode, isDark),
        peek = { KatexWebViewPool.peek(latex, displayMode, isDark, PREVIEW_FONT_PX) },
        render = { KatexWebViewPool.render(context, latex, displayMode, isDark, PREVIEW_FONT_PX) },
    )
    when (val phase = load.phase) {
        FormulaPhase.Loading -> Box(
            if (displayMode) modifier.fillMaxWidth().height(44.dp) else modifier.widthIn(min = 20.dp).height(20.dp),
        )
        // LaTeX source reads left-to-right.
        FormulaPhase.Failed -> KeepLtr {
            Text(
                text = latex,
                modifier = modifier,
                fontFamily = FontFamily.Monospace,
                // style: exception (Markdown and code: LaTeX source shown while the formula cannot be drawn)
                fontSize = 14.sp,
                color = MaterialTheme.colorScheme.onSurface,
            )
        }
        is FormulaPhase.Ready -> FormulaImage(phase.value, latex, modifier)
    }
}

@Composable
private fun FormulaImage(result: KatexRenderResult, latex: String, modifier: Modifier) {
    val image = remember(result) { result.bitmap.asImageBitmap() }
    Image(
        bitmap = image,
        contentDescription = stringResource(R.string.markdown_math_a11y, latex),
        modifier = modifier.size(result.size.width.dp, result.size.height.dp),
    )
}

internal sealed interface FormulaPhase<out T> {
    data object Loading : FormulaPhase<Nothing>
    data object Failed : FormulaPhase<Nothing>
    data class Ready<T>(val value: T) : FormulaPhase<T>
}

@Stable
internal class FormulaLoad<T>(initial: FormulaPhase<T>) {
    var phase: FormulaPhase<T> by mutableStateOf(initial)
}

/**
 * Where one formula is on its way to the screen. A new [key] gets a new [FormulaLoad], so the previous
 * formula is never drawn under it and a late answer for an old key lands somewhere nothing reads;
 * [peek] lets a cached formula paint in its first frame.
 */
@Composable
internal fun <T : Any> rememberFormulaLoad(key: Any, peek: () -> T?, render: suspend () -> T?): FormulaLoad<T> {
    val load = remember(key) { FormulaLoad<T>(peek()?.let { FormulaPhase.Ready(it) } ?: FormulaPhase.Loading) }
    LaunchedEffect(key) {
        if (load.phase !is FormulaPhase.Loading) return@LaunchedEffect
        val rendered = render()
        currentCoroutineContext().ensureActive()
        load.phase = rendered?.let { FormulaPhase.Ready(it) } ?: FormulaPhase.Failed
    }
    return load
}
