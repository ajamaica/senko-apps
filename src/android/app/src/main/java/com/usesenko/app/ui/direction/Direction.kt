package com.usesenko.app.ui.direction

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.outlined.FormatListNumbered
import androidx.compose.material.icons.outlined.FormatListNumberedRtl
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.ParagraphStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection

/**
 * Forces left-to-right layout for [content] (code, numbers, media controls). The island changes its subtree only: its
 * root is still placed by the mirrored parent, so give the root the island's full size (fillMaxSize/fillMaxWidth) when
 * the content inside uses physical coordinates.
 */
@Composable
fun KeepLtr(content: @Composable () -> Unit) {
    CompositionLocalProvider(
        LocalReadingDirection provides (LocalReadingDirection.current ?: LocalLayoutDirection.current),
        LocalLayoutDirection provides LayoutDirection.Ltr,
    ) {
        content()
    }
}

/** The app's reading direction outside the nearest [KeepLtr] island; null outside every island. */
private val LocalReadingDirection = staticCompositionLocalOf<LayoutDirection?> { null }

/** Inside a [KeepLtr] island, lays [content] out in the app's reading direction again: chrome the island hosts (menus). */
@Composable
fun ReadingDirection(content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalLayoutDirection provides (LocalReadingDirection.current ?: LocalLayoutDirection.current)) {
        content()
    }
}

/**
 * True when the reading start edge is the physical right edge (RTL). For the few places that do physical math which
 * must follow reading order: popup x positions, transform origins, draw coordinates, drag reversal.
 */
val LayoutDirection.startsOnRight: Boolean get() = this == LayoutDirection.Rtl

/** Physical left of a [size]-wide span placed [inset] from the reading start edge of a [container]-wide box. */
fun startAlignedLeft(inset: Float, size: Float, container: Float, direction: LayoutDirection): Float =
    if (direction.startsOnRight) container - inset - size else inset

/** Converts a physical horizontal delta into a reading-order delta (flipped in RTL). */
fun readingDelta(dx: Float, direction: LayoutDirection): Float =
    if (direction.startsOnRight) -dx else dx

/** Offsets the content by [x] in reading direction: positive moves toward the end edge. */
fun Modifier.readingOffset(x: Dp): Modifier = layout { measurable, constraints ->
    val placeable = measurable.measure(constraints)
    // placeRelative already mirrors x in RTL, so positive x moves toward the end edge.
    val dx = x.roundToPx()
    layout(placeable.width, placeable.height) {
        placeable.placeRelative(dx, 0)
    }
}

/**
 * Places the content with its top-left corner at a physical [point] in the parent (pointer positions, camera or
 * canvas coordinates), whatever the layout direction. Modifier.offset would mirror such a point in RTL. It takes the
 * parent's full (bounded) width so the parent's start alignment can't move it, and keeps the content's own height.
 * Only use it in a parent that already fills a bounded width and aligns its children to the top (a fillMaxSize
 * overlay, a canvas box): in a wrap-content parent the reported full width would grow the parent. There, use
 * `Modifier.align(AbsoluteAlignment.TopLeft/CenterLeft).absoluteOffset { … }` instead.
 */
fun Modifier.physicalPosition(point: Density.(contentSize: IntSize) -> IntOffset): Modifier = layout { measurable, constraints ->
    val placeable = measurable.measure(constraints.copy(minWidth = 0, minHeight = 0))
    val width = if (constraints.hasBoundedWidth) constraints.maxWidth else placeable.width
    layout(width, placeable.height) {
        // place, not placeRelative: the point is physical.
        placeable.place(point(IntSize(placeable.width, placeable.height)))
    }
}

/**
 * Draws [block] mirrored in RTL. For chrome drawn toward one edge (a scroll thumb on the end edge, a divider between
 * mirrored cells, a selection pill under mirrored segments, a sweep in reading order). Content drawing stays physical.
 */
fun DrawScope.inReadingDirection(block: DrawScope.() -> Unit) {
    if (layoutDirection.startsOnRight) scale(-1f, 1f) { block() } else block()
}

/**
 * The numbered-list glyph for [direction]. Material draws a separate right-to-left one: mirroring the left-to-right
 * glyph would flip its digits, so [mirrorInRtl] can't be used and no AutoMirrored version exists.
 */
fun numberedListGlyph(direction: LayoutDirection): ImageVector =
    if (direction.startsOnRight) Icons.Outlined.FormatListNumberedRtl else Icons.Outlined.FormatListNumbered

/**
 * The skip-to-the-end glyph for [direction]: SkipNext has no AutoMirrored version, and SkipPrevious is its mirror
 * image, so a component that takes an [ImageVector] (no [mirrorInRtl] on the glyph) can still point to the end.
 */
fun skipToEndGlyph(direction: LayoutDirection): ImageVector =
    if (direction.startsOnRight) Icons.Filled.SkipPrevious else Icons.Filled.SkipNext

/** Mirrors the content horizontally when the layout direction is RTL (directional icons). */
fun Modifier.mirrorInRtl(): Modifier = drawWithContent {
    if (layoutDirection.startsOnRight) {
        scale(-1f, 1f) { this@drawWithContent.drawContent() }
    } else {
        drawContent()
    }
}

/**
 * Lays a field's text out left-to-right whatever the app direction: URLs, numbers, keys, code. The field's label,
 * icons and frame still mirror (the text sits on the left of a mirrored field, like iOS's islanded text fields).
 */
fun TextStyle.leftToRight(): TextStyle = copy(textDirection = TextDirection.Ltr)

/** Keyboards whose text is left-to-right syntax (URLs, numbers, emails, phone numbers): their fields use [leftToRight]. */
fun KeyboardType.typesLeftToRight(): Boolean = this == KeyboardType.Uri || this == KeyboardType.Email || this == KeyboardType.Phone ||
    this == KeyboardType.Number || this == KeyboardType.NumberPassword || this == KeyboardType.Decimal

/**
 * Lays localized chrome text out in the app's direction. Compose's default follows the locale's direction, not the
 * layout's, so under Senko's in-app language or a test host an Arabic label that starts with a Latin brand ("GitHub …")
 * could resolve left-to-right and scramble.
 */
@Composable
fun TextStyle.inAppDirection(): TextStyle =
    copy(textDirection = if (LocalLayoutDirection.current.startsOnRight) TextDirection.Rtl else TextDirection.Ltr)

/** Lets each paragraph pick its direction from its first strong character. */
fun TextStyle.withContentDirection(): TextStyle = copy(textDirection = TextDirection.Content)

/**
 * Lays [content] out in [text]'s own direction (its first strong character), else the surrounding direction: a title
 * row whose title and pin should start on the title's start edge, like iOS's readsInOwnDirection.
 */
@Composable
fun ReadsInOwnDirection(text: String, content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalLayoutDirection provides (contentDirection(text) ?: LocalLayoutDirection.current)) {
        content()
    }
}

/**
 * [text] for display, each paragraph with its direction fixed from its own first strong character. Compose's content
 * direction already does that per paragraph, but a paragraph with no strong character (digits, an emoji line) falls
 * back to the app direction; here it inherits the previous strong paragraph's direction (else [fallback]), the iOS
 * rule. Each paragraph is its own ParagraphStyle range, which already breaks the line, so the newlines are not kept
 * (a range ending in one would add a blank line); an empty paragraph holds a zero-width space so it keeps its line.
 * Display only: copy and selection should use the original text.
 */
fun contentDirectedParagraphs(text: String, fallback: LayoutDirection): AnnotatedString = buildAnnotatedString {
    var previous: LayoutDirection? = null
    for (paragraph in text.split('\n')) {
        val own = contentDirection(paragraph)
        val direction = own ?: previous ?: fallback
        if (own != null) previous = own
        val start = length
        append(paragraph.ifEmpty { ZERO_WIDTH_SPACE })
        addStyle(ParagraphStyle(textDirection = if (direction.startsOnRight) TextDirection.Rtl else TextDirection.Ltr), start, length)
    }
}

private const val ZERO_WIDTH_SPACE = "\u200B"

/** First-strong direction of [text]; null when it has no strong character. */
fun contentDirection(text: String): LayoutDirection? {
    var i = 0
    while (i < text.length) {
        val cp = text.codePointAt(i)
        when (Character.getDirectionality(cp)) {
            Character.DIRECTIONALITY_LEFT_TO_RIGHT -> return LayoutDirection.Ltr
            Character.DIRECTIONALITY_RIGHT_TO_LEFT,
            Character.DIRECTIONALITY_RIGHT_TO_LEFT_ARABIC -> return LayoutDirection.Rtl
        }
        i += Character.charCount(cp)
    }
    return null
}
