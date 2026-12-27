package com.usesenko.app.ui.style

import android.os.Bundle
import com.usesenko.app.ui.theme.senkoSpec
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.LocalReduceMotion
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.foundation.layout.offset
import androidx.compose.animation.core.animateDpAsState
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Density
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.Dp
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoBadge
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoChoiceRow
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMark
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoModeControl
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoProgressBar
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.components.SenkoSheetScaffold
import com.usesenko.app.ui.components.SenkoSliderRow
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoTone
import com.usesenko.app.ui.components.SuiteMode
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoElevation
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoTheme
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.StyleColorHex

/**
 * What the gallery shows, by token name in display order; the unit test holds each list against tokens.json. The
 * sections below draw from these, so a token can only be listed if it is drawn.
 */
internal object StyleGalleryContent {
    val colourNames = listOf(
        "paper", "surface", "raised", "ink", "secondary", "ember", "onEmber", "line", "error", "onError",
        "success", "warning", "sage", "lilac", "peach", "sand", "promo", "scrim", "overlay", "onOverlay", "thumb", "shadow",
    )
    val typeRoles = listOf("display", "title", "headline", "body", "footnote", "caption", "micro")

    /** Keyed by the token file's keys; the label drawn is "s" plus the key. */
    val spaces: Map<String, Dp> = linkedMapOf(
        "0" to SenkoSpace.s0, "2" to SenkoSpace.s2, "4" to SenkoSpace.s4, "6" to SenkoSpace.s6, "8" to SenkoSpace.s8,
        "10" to SenkoSpace.s10, "12" to SenkoSpace.s12, "14" to SenkoSpace.s14, "16" to SenkoSpace.s16,
        "18" to SenkoSpace.s18, "20" to SenkoSpace.s20, "24" to SenkoSpace.s24, "32" to SenkoSpace.s32,
    )
    val radii: Map<String, Shape> = linkedMapOf(
        "none" to RoundedCornerShape(SenkoRadius.none), "xs" to RoundedCornerShape(SenkoRadius.xs),
        "sm" to RoundedCornerShape(SenkoRadius.sm), "md" to RoundedCornerShape(SenkoRadius.md),
        "lg" to RoundedCornerShape(SenkoRadius.lg), "xl" to RoundedCornerShape(SenkoRadius.xl),
        "sheet" to RoundedCornerShape(SenkoRadius.sheet), "capsule" to CircleShape, "circle" to CircleShape,
        "settingsGroup" to RoundedCornerShape(SenkoRadius.settingsGroup),
    )
    val borders: Map<String, Dp> = linkedMapOf(
        "hairline" to SenkoBorder.hairline, "regular" to SenkoBorder.regular, "strong" to SenkoBorder.strong,
    )
    /** `rail` is iOS-only and has no Android entry. */
    val icons: Map<String, Dp> = linkedMapOf(
        "small" to SenkoIconSize.small, "inline" to SenkoIconSize.inline, "control" to SenkoIconSize.control,
        "large" to SenkoIconSize.large, "display" to SenkoIconSize.display, "hero" to SenkoIconSize.hero,
    )
    /** Control metrics keyed by their path under `control` in the token file (the Android side of a platform value). */
    val controls: Map<String, Dp> = linkedMapOf(
        "action.height" to SenkoControl.Action.height, "action.compactHeight" to SenkoControl.Action.compactHeight,
        "action.paddingHorizontal" to SenkoControl.Action.paddingHorizontal, "action.border" to SenkoControl.Action.border,
        "circle.diameter" to SenkoControl.Circle.diameter, "circle.glyph" to SenkoControl.Circle.glyph,
        "hitArea" to SenkoControl.hitArea,
        "field.height" to SenkoControl.Field.height, "field.radius" to SenkoControl.Field.radius,
        "field.paddingHorizontal" to SenkoControl.Field.paddingHorizontal,
        "field.borderWidth" to SenkoControl.Field.borderWidth,
        "field.borderWidthFocused" to SenkoControl.Field.borderWidthFocused,
        "field.labelGap" to SenkoControl.Field.labelGap,
        "modeControl.height" to SenkoControl.ModeControl.height, "modeControl.radius" to SenkoControl.ModeControl.radius,
        "modeControl.pillRadius" to SenkoControl.ModeControl.pillRadius,
        "slider.touchHeight" to SenkoControl.Slider.touchHeight, "slider.drawnTrack" to SenkoControl.Slider.drawnTrack,
        "spinner.regular" to SenkoControl.Spinner.regular, "spinner.small" to SenkoControl.Spinner.small,
        "spinner.stroke" to SenkoControl.Spinner.stroke, "progressBar.height" to SenkoControl.progressBarHeight,
        "settingsRow.height" to SenkoControl.settingsRowHeight,
    )

    /** The motion tokens as the gallery writes them, keyed by their name in the token file. */
    val motion: Map<String, String> = linkedMapOf(
        "quick" to "${SenkoMotion.QUICK} ms, taps and toggles",
        "standard" to "${SenkoMotion.STANDARD} ms, selection, show and hide",
        "emphasized" to "${SenkoMotion.EMPHASIZED} ms, layout changes",
        "entrance" to "${SenkoMotion.ENTRANCE} ms, entrances",
        "ease" to "cubic-bezier(${SenkoMotion.EaseCurve.joinToString(", ") { it.toString().removeSuffix(".0") }})",
        "settle" to "spring, response ${SenkoMotion.SETTLE_RESPONSE}, damping ${SenkoMotion.SETTLE_DAMPING}",
        "toast" to "short ${SenkoMotion.TOAST_SHORT} ms, long ${SenkoMotion.TOAST_LONG} ms",
        "press.scale" to "${SenkoMotion.PRESS_SCALE}, a pressed control",
        "swap.scale" to "${SenkoMotion.SWAP_SCALE}, the size an arriving glyph starts from",
        "rise" to "${SenkoMotion.RISE}, how far an arriving element travels",
        "stagger" to "${SenkoMotion.STAGGER_STEP} ms apart, items after the ${SenkoMotion.STAGGER_MAX}th arrive with it",
        "drag.resistance" to "${SenkoMotion.DRAG_RESISTANCE}, finger travel applied past an end stop",
        "loop" to "cycle ${SenkoMotion.LOOP_CYCLE} ms, pulse ${SenkoMotion.LOOP_PULSE} ms each way, pass ${SenkoMotion.LOOP_PASS} ms",
    )
    /** The micro-animation patterns that have a helper, in the order the Motion section plays them. */
    val microAnimationNames: List<String> get() = microAnimations.keys.toList()
    val componentNames: List<String> get() = componentSections.keys.toList()
    val tokenSectionNames: List<String> get() = tokenSections.keys.toList()
}

/**
 * The token sections in display order, keyed by the title drawn; the screen draws exactly these. Each takes whether
 * the gallery is dark.
 */
internal val tokenSections: Map<String, @Composable (Boolean) -> Unit> = linkedMapOf(
    "Colours" to { dark -> ColoursSection(dark) },
    "Type" to { _ -> TypeSection() },
    "Space" to { _ -> SpaceSection() },
    "Radius and border" to { _ -> RadiusSection() },
    "Icon sizes" to { _ -> IconSection() },
    "Elevation" to { _ -> ElevationSection() },
    "Control" to { _ -> ControlSection() },
    "Motion" to { _ -> MotionSection() },
)

/** The in-app text sizes Settings › Appearance offers. */
private val AppTextScales = listOf(0.88f, 0.94f, 1.0f, 1.06f, 1.12f, 1.21f)

private enum class Appearance(val label: String) { System("System"), Light("Light"), Dark("Dark") }

/**
 * Debug builds only (Settings > Style). Shows every Senko Style 1.0 token and component live. The appearance
 * menu, the two text-size sliders (the system font scale and the app's own text size) and the Reduce Motion switch
 * change this screen only. Its own layout uses tokens only.
 */
class StyleGalleryActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val start = when (intent.getStringExtra("theme")) {
            "dark" -> Appearance.Dark
            "light" -> Appearance.Light
            else -> Appearance.System
        }
        val startScale = intent.getFloatExtra("scale", 1f)
        val startAppScale = intent.getFloatExtra("appScale", 1f)
        setContent {
            var appearance by rememberSaveable { mutableStateOf(start) }
            var scale by rememberSaveable { mutableFloatStateOf(startScale) }
            var appScale by rememberSaveable { mutableFloatStateOf(startAppScale) }
            val dark = when (appearance) {
                Appearance.System -> androidx.compose.foundation.isSystemInDarkTheme()
                Appearance.Light -> false
                Appearance.Dark -> true
            }
            val base = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(base.density, scale)) {
                SenkoTheme(darkTheme = dark, fontScale = appScale) {
                    val systemReduceMotion = LocalReduceMotion.current
                    var preview by rememberSaveable { mutableStateOf<Boolean?>(null) }
                    val reduceMotion = preview ?: systemReduceMotion
                    CompositionLocalProvider(LocalReduceMotion provides reduceMotion) {
                        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                            StyleGallery(
                                appearance = appearance, onAppearance = { appearance = it },
                                scale = scale, onScale = { scale = it }, appScale = appScale, onAppScale = { appScale = it },
                                reduceMotion = reduceMotion, onReduceMotion = { preview = it },
                                dark = dark, onClose = ::finish,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun StyleGallery(
    appearance: Appearance, onAppearance: (Appearance) -> Unit,
    scale: Float, onScale: (Float) -> Unit, appScale: Float, onAppScale: (Float) -> Unit,
    reduceMotion: Boolean, onReduceMotion: (Boolean) -> Unit, dark: Boolean, onClose: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    var menuOpen by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxSize().statusBarsPadding(), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = SenkoSpace.s32 * 20).fillMaxSize().testTag("style-gallery")) {
            Row(
                Modifier.fillMaxWidth().padding(start = SenkoSpace.s20, end = SenkoSpace.s8),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("Style", Modifier.weight(1f), style = SenkoType.title, color = colors.onSurface)
                Box {
                    SenkoIconButton(Icons.Outlined.Palette, "Appearance", onClick = { menuOpen = true })
                    SenkoMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }, alignEnd = true) {
                        Appearance.entries.forEach { option ->
                            SenkoMenuItem(option.label, { onAppearance(option); menuOpen = false }, selected = option == appearance)
                        }
                    }
                }
                SenkoCloseButton(onClick = onClose)
            }
            Column(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState()).navigationBarsPadding()
                    .padding(horizontal = SenkoSpace.s20, vertical = SenkoSpace.s12),
                verticalArrangement = Arrangement.spacedBy(SenkoSpace.s24),
            ) {
                SenkoSliderRow(
                    label = "Text size", value = scale, onValueChange = onScale, valueRange = 1f..2f,
                    valueText = "%.2f".format(scale) + "x", steps = 3,
                )
                // The app's own text size (Settings › Appearance), which SenkoTheme hands to every type role.
                SenkoSliderRow(
                    label = "App text size", value = appScale,
                    onValueChange = { v -> onAppScale(AppTextScales.minBy { kotlin.math.abs(it - v) }) },
                    valueRange = AppTextScales.first()..AppTextScales.last(),
                    valueText = "%.2f".format(appScale) + "x",
                )
                SwitchRow(
                    "Reduce Motion", reduceMotion, onReduceMotion, Modifier.testTag("style-reduce-motion"),
                    subtitle = "Previews this screen with animations on or off.",
                )
                StyleGalleryContent.tokenSectionNames.forEach { name -> tokenSections.getValue(name).invoke(dark) }
                ComponentSections()
                Spacer(Modifier.height(SenkoSpace.s32))
            }
        }
    }
}

@Composable
internal fun Section(name: String, content: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().testTag("style-section-$name"), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
        Text(name, style = SenkoType.headline, color = MaterialTheme.colorScheme.onSurface)
        content()
    }
}

@Composable
internal fun Caption(text: String) =
    Text(text, style = SenkoType.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
internal fun State(label: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
        Caption(label)
        content()
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun Wrap(content: @Composable () -> Unit) =
    FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) { content() }

@Composable
private fun ColoursSection(dark: Boolean) {
    val palette = LocalSenkoPalette.current
    Section("Colours") {
        StyleGalleryContent.colourNames.forEach { name ->
            val (day, night) = StyleColorHex.getValue(name)
            val rgb = if (dark) night else day
            val alpha = when (name) {
                "scrim" -> palette.scrim.alpha
                "overlay" -> palette.overlay.alpha
                "shadow" -> palette.shadow.alpha
                else -> 1f
            }
            val colour = Color(0xFF000000L or rgb).copy(alpha = alpha)
            val hex = "#%06X".format(rgb) + if (alpha < 1f) " at ${Math.round(alpha * 100)}%" else ""
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                Box(
                    Modifier.size(SenkoControl.Circle.diameter).background(colour, RoundedCornerShape(SenkoRadius.sm))
                        .border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.sm)),
                )
                Text(name, Modifier.weight(1f), style = SenkoType.body, color = MaterialTheme.colorScheme.onSurface)
                Text(hex, style = SenkoType.footnote, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun TypeSection() {
    val styles: Map<String, Pair<TextStyle, String>> = mapOf(
        "display" to (SenkoType.display to "28"), "title" to (SenkoType.title to "22"),
        "headline" to (SenkoType.headline to "17"), "body" to (SenkoType.body to "15"),
        "footnote" to (SenkoType.footnote to "13"), "caption" to (SenkoType.caption to "12"),
        "micro" to (SenkoType.micro to "11"),
    )
    Section("Type") {
        StyleGalleryContent.typeRoles.forEach { role ->
            val (style, size) = styles.getValue(role)
            Column {
                Caption("$role, $size sp")
                Text("Senko keeps the work tidy", style = style, color = MaterialTheme.colorScheme.onSurface)
            }
        }
    }
}

@Composable
private fun Bar(label: String, size: Dp) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
        Text(label, Modifier.widthIn(min = SenkoSpace.s32 * 2), style = SenkoType.footnote, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Box(Modifier.width(size).height(SenkoSpace.s12).background(MaterialTheme.colorScheme.primary))
    }
}

@Composable
private fun SpaceSection() {
    Section("Space") { StyleGalleryContent.spaces.forEach { (key, size) -> Bar("s$key  ${size.value.toInt()}", size) } }
}

@Composable
private fun RadiusSection() {
    val colors = MaterialTheme.colorScheme
    Section("Radius and border") {
        Wrap {
            StyleGalleryContent.radii.forEach { (name, shape) ->
                State(name) {
                    val high = if (name == "capsule") SenkoControl.hitArea else SenkoControl.hitArea + SenkoSpace.s16
                    Box(Modifier.width(SenkoControl.hitArea + SenkoSpace.s16).height(high).background(colors.surfaceContainer, shape).border(SenkoBorder.regular, colors.outlineVariant, shape))
                }
            }
        }
        Wrap {
            StyleGalleryContent.borders.forEach { (name, width) ->
                State("$name ${width.value}") {
                    Box(Modifier.size(SenkoControl.hitArea).border(width, colors.onSurface, RoundedCornerShape(SenkoRadius.sm)))
                }
            }
        }
    }
}

@Composable
private fun IconSection() {
    Section("Icon sizes") {
        Wrap {
            StyleGalleryContent.icons.forEach { (name, size) ->
                State("$name ${size.value.toInt()}") {
                    androidx.compose.material3.Icon(Icons.Outlined.Star, null, Modifier.size(size), tint = MaterialTheme.colorScheme.primary)
                }
            }
        }
    }
}

@Composable
private fun ElevationSection() {
    val levels = listOf("raised" to SenkoElevation.raised, "dialog" to SenkoElevation.dialog, "popup" to SenkoElevation.popup, "menu" to SenkoElevation.menu)
    Section("Elevation") {
        Wrap {
            levels.forEach { (name, level) ->
                State("$name ${level.value.toInt()}") {
                    Box(
                        Modifier.padding(SenkoSpace.s4)
                            .shadow(level, RoundedCornerShape(SenkoRadius.md))
                            .size(SenkoControl.hitArea + SenkoSpace.s16).background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.md)),
                    )
                }
            }
        }
    }
}

@Composable
private fun ControlSection() {
    Section("Control") {
        Caption("Control metrics (SenkoControl); each bar is drawn at its value.")
        StyleGalleryContent.controls.forEach { (name, size) -> Bar("$name  ${size.value.toString().removeSuffix(".0")}", size) }
    }
}

@Composable
private fun MotionSection() {
    val colors = MaterialTheme.colorScheme
    val reduceMotion = LocalReduceMotion.current
    var atEnd by remember { mutableStateOf(false) }
    val track = SenkoControl.hitArea * 4
    val travel = track - SenkoIconSize.control
    val eased by animateDpAsState(if (atEnd) travel else SenkoSpace.s0, senkoSpec(SenkoMotion.EMPHASIZED), label = "eased")
    val settled by animateDpAsState(
        if (atEnd) travel else SenkoSpace.s0, SenkoMotion.settleSpec(reduceMotion), label = "settled",
    )
    Section("Motion") {
        Caption("Durations and curves (SenkoMotion). Remove animations lands the dots at once.")
        StyleGalleryContent.motion.forEach { (name, value) ->
            Column {
                Text(name, style = SenkoType.emphasis(SenkoType.body), color = colors.onSurface)
                Caption(value)
            }
        }
        listOf("emphasized" to eased, "settle" to settled).forEach { (name, offset) ->
            State(name) {
                Box(Modifier.width(track).height(SenkoIconSize.control), contentAlignment = Alignment.CenterStart) {
                    Box(Modifier.fillMaxWidth().height(SenkoControl.Slider.drawnTrack).background(colors.surfaceContainerHigh, CircleShape))
                    Box(Modifier.offset(x = offset).size(SenkoIconSize.control).background(colors.primary, CircleShape))
                }
            }
        }
        SenkoActionButton(
            "Play", Icons.Outlined.PlayArrow, { atEnd = !atEnd }, kind = SenkoActionKind.Secondary,
            size = SenkoActionSize.Compact, modifier = Modifier.testTag("style-motion-play"),
        )
        Text(
            "Micro animations", Modifier.padding(top = SenkoSpace.s12), style = SenkoType.headline, color = colors.onSurface,
        )
        microAnimations.forEach { (name, sample) ->
            Column(
                Modifier.fillMaxWidth().padding(bottom = SenkoSpace.s8).testTag("style-micro-$name"),
                verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4),
            ) {
                Text(name, style = SenkoType.emphasis(SenkoType.body), color = colors.onSurface)
                sample()
            }
        }
    }
}
