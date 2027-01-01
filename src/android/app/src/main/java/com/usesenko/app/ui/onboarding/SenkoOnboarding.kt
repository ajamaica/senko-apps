package com.usesenko.app.ui.onboarding

import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.platform.LocalLayoutDirection
import com.usesenko.app.ui.direction.skipToEndGlyph
import com.usesenko.app.ui.components.SenkoActionArrangement
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import kotlinx.coroutines.delay
import kotlin.math.roundToInt

/** Local illustrative cards only: no network, booking, tool execution, or permission request. */
@Composable
fun SenkoOnboarding(onDone: () -> Unit) {
    var step by rememberSaveable { mutableIntStateOf(0) }
    BackHandler { if (step > 0) step-- else onDone() }
    val colors = MaterialTheme.colorScheme
    val duration = if (com.usesenko.app.ui.theme.LocalReduceMotion.current) 0 else com.usesenko.app.ui.theme.SenkoMotion.STANDARD
    Scaffold(
        containerColor = colors.background,
        topBar = {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                Row(Modifier.widthIn(max = 600.dp).fillMaxWidth().statusBarsPadding().padding(horizontal = 28.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    // style: exception (Brand marks and mascot: the Senko mark beside the wordmark, its drawn size)
                    Icon(painterResource(R.drawable.senko_mark), null, Modifier.size(28.dp), tint = colors.primary)
                    Text("senko", Modifier.padding(start = SenkoSpace.s10), fontSize = (25 / LocalDensity.current.fontScale).sp, fontWeight = FontWeight.Bold, letterSpacing = (-1).sp)
                    Spacer(Modifier.weight(1f))
                    // Skip points to the end of the steps, so it mirrors with them.
                    val skipIcon = skipToEndGlyph(LocalLayoutDirection.current)
                    SenkoActionButton(stringResource(R.string.common_skip), skipIcon, onDone,
                        kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                }
            }
        },
        bottomBar = {
            Box(Modifier.fillMaxWidth().background(colors.background), contentAlignment = Alignment.Center) {
                Column(Modifier.widthIn(max = 600.dp).fillMaxWidth().navigationBarsPadding().padding(horizontal = 28.dp).padding(bottom = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(Modifier.heightIn(min = SenkoControl.hitArea), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
                        repeat(3) { index ->
                            Box(Modifier.size(if (index == step) 26.dp else SenkoSpace.s8, 5.dp)
                                .background(if (index == step) colors.primary else colors.outlineVariant, CircleShape))
                        }
                        Text(stringResource(R.string.onboarding_step_of_three, step + 1), Modifier.padding(start = 6.dp),
                            style = MaterialTheme.typography.labelMedium, color = colors.onSurfaceVariant)
                        Spacer(Modifier.weight(1f))
                        if (step > 0) SenkoActionButton(stringResource(R.string.back), Icons.AutoMirrored.Filled.KeyboardArrowLeft, { step-- },
                            kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                    }
                    SenkoActionButton(stringResource(when (step) {
                        0 -> R.string.kyoto_intro_next_idea
                        1 -> R.string.kyoto_intro_next_answers
                        else -> R.string.kyoto_intro_next_plan
                    }), Icons.AutoMirrored.Outlined.ArrowForward, { if (step < 2) step++ else onDone() },
                        modifier = Modifier.fillMaxWidth(), arrangement = SenkoActionArrangement.Forward)
                }
            }
        }
    ) { padding ->
        AnimatedContent(targetState = step, modifier = Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding),
            transitionSpec = { com.usesenko.app.ui.theme.SenkoMotion.fadeIn(duration) togetherWith com.usesenko.app.ui.theme.SenkoMotion.fadeOut(duration) }, label = "Onboarding page") { page ->
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
                Column(Modifier.widthIn(max = 600.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 28.dp, vertical = 20.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(24.dp)) {
                    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.Start, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text(stringResource(when (page) {
                            0 -> R.string.identity_intro_title_idea
                            1 -> R.string.identity_intro_title_create
                            else -> R.string.identity_intro_title_yours
                        }), style = SenkoType.display, color = if (page == 0) colors.primary else colors.onBackground,
                            textAlign = TextAlign.Start, modifier = Modifier.semantics { heading() })
                        Text(stringResource(when (page) {
                            0 -> R.string.identity_intro_subtitle_idea
                            1 -> R.string.identity_intro_subtitle_create
                            else -> R.string.kyoto_intro_subtitle_plan
                        }), style = MaterialTheme.typography.bodyLarge, textAlign = TextAlign.Start, color = colors.onSurfaceVariant)
                    }
                    key(page) { IdentityScene(page) }

                }
            }
        }
    }
}

/** Labelled examples only: these do not execute tasks or imply live progress. */
@Composable
private fun IdentityScene(page: Int) {
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        IdentityReveal { IdentityExample(page * 2) }
        IdentityReveal(delayMs = 120) { IdentityExample(page * 2 + 1) }
    }
}

@Composable
private fun IdentityExample(kind: Int) {
    val palette = com.usesenko.app.ui.theme.LocalSenkoIdentity.current
    val titles = listOf(R.string.identity_sheets, R.string.identity_docs, R.string.identity_photos,
        R.string.identity_slides, R.string.identity_websites, R.string.identity_organize)
    val surface = listOf(palette.sage, palette.sand, palette.lilac, palette.peach, palette.peach, palette.sage)[kind]
    Surface(shape = RoundedCornerShape(SenkoRadius.lg), color = surface) {
        Column(Modifier.fillMaxWidth().padding(22.dp).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(titles[kind]), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Medium)
                Text(stringResource(R.string.kyoto_intro_example), style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.7f))
            }
            // A still photograph of a paper model, the one the website shows for the same example: only the card
            // around it enters. Both pictures of a page share one shape, so the cards match at any width.
            // The paper is light in both appearances; on the dark surfaces it takes the scrim so it does not glare.
            val dim = if (com.usesenko.app.ui.theme.LocalChatPalette.current.isDark) com.usesenko.app.ui.theme.LocalSenkoPalette.current.scrim else null
            Image(painterResource(IdentityPictures[kind]), null,
                Modifier.fillMaxWidth().aspectRatio(IDENTITY_PICTURE_SHAPE).clip(RoundedCornerShape(SenkoRadius.sm))
                    .drawWithContent { drawContent(); if (dim != null) drawRect(dim) }.clearAndSetSemantics {},
                alignment = IdentityPictureCrop(IdentityPictureFocus[kind]), contentScale = ContentScale.Crop)
        }
    }
}

private val IdentityPictures = listOf(R.drawable.onboarding_sheets, R.drawable.onboarding_docs, R.drawable.onboarding_photos,
    R.drawable.onboarding_slides, R.drawable.onboarding_websites, R.drawable.onboarding_organize)

/** Width over height of the picture box. */
internal const val IDENTITY_PICTURE_SHAPE = 2f

/**
 * The model's vertical centre in each picture, as a share of the picture's height from the top, in the order Sheets,
 * Docs, Photos, Slides, Websites, Organize. Every model is centred across the width. Mirrors iOS.
 */
internal val IdentityPictureFocus = listOf(624f, 577f, 593f, 624f, 672f, 687f).map { it / 1250f }

/**
 * Crops a picture that covers its box around the paper model, not around the middle of the file: [focus] sits as near
 * the box's middle as the picture's own top and bottom allow.
 */
internal class IdentityPictureCrop(private val focus: Float) : Alignment {
    override fun align(size: IntSize, space: IntSize, layoutDirection: LayoutDirection): IntOffset {
        val top = (space.height / 2f - size.height * focus).coerceAtLeast((space.height - size.height).toFloat()).coerceAtMost(0f)
        return IntOffset((space.width - size.width) / 2, top.roundToInt())
    }
}

/** One finite entrance, honoring system animator settings. */
@Composable
private fun IdentityReveal(delayMs: Long = 0, content: @Composable () -> Unit) {
    val animate = !com.usesenko.app.ui.theme.LocalReduceMotion.current
    val progress = remember { Animatable(if (animate) 0f else 1f) }
    val distance = with(LocalDensity.current) { 12.dp.toPx() }
    LaunchedEffect(animate) {
        if (animate) { delay(delayMs); progress.animateTo(1f, com.usesenko.app.ui.theme.SenkoMotion.tween(com.usesenko.app.ui.theme.SenkoMotion.ENTRANCE)) }
        else progress.snapTo(1f)
    }
    Box(Modifier.graphicsLayer { alpha=progress.value; translationY=distance*(1-progress.value) }) { content() }
}
