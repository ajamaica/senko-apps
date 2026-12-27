package com.usesenko.app.ui.onboarding

import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.LinearEasing
import androidx.compose.foundation.Canvas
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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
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

/** Illustrations only: these do not execute tasks or imply live progress. */
@Composable
private fun IdentityScene(page: Int) {
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        IdentityReveal { IdentityExample(page * 2, false, delayMs = 200) }
        IdentityReveal(delayMs = 120) { IdentityExample(page * 2 + 1, true, delayMs = 700) }
    }
}

@Composable
private fun IdentityExample(kind: Int, compact: Boolean, delayMs: Long = 0) {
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
            IdentityDrawing(kind, delayMs, Modifier.fillMaxWidth().height(if (compact) 70.dp else 150.dp).clip(RoundedCornerShape(SenkoRadius.sm)).clearAndSetSemantics {})
        }
    }
}

/**
 * Illustrations only, never live progress. Each example plays one pass of its work (cells settle, lines
 * write, shapes enter) and then rests; reduced motion shows the finished artwork at once. Mirrors iOS.
 */
@Composable
private fun IdentityDrawing(kind: Int, delayMs: Long, modifier: Modifier) {
    val palette = com.usesenko.app.ui.theme.LocalSenkoIdentity.current
    val colors = MaterialTheme.colorScheme
    val reduceMotion = com.usesenko.app.ui.theme.LocalReduceMotion.current
    val progress = remember { Animatable(if (reduceMotion) 1f else 0f) }
    LaunchedEffect(reduceMotion) {
        if (reduceMotion) progress.snapTo(1f)
        // Linear on purpose: each step of the drawing eases itself (SenkoMotion.step) inside this one steady pass.
        // style: exception (Motion: one pass of an onboarding example, linear at EXAMPLE_PASS)
        else { delay(delayMs); progress.animateTo(1f, tween(com.usesenko.app.ui.theme.SenkoMotion.EXAMPLE_PASS, easing = LinearEasing)) }
    }
    Canvas(modifier) {
        val t = progress.value
        fun step(a: Float, b: Float) = com.usesenko.app.ui.theme.SenkoMotion.step(t, a, b)
        val w = size.width; val h = size.height
        val ink = colors.onSurface; val accent = colors.primary
        fun rect(x: Float, y: Float, width: Float, height: Float, color: androidx.compose.ui.graphics.Color, radius: Float = 4f, alpha: Float = 1f) {
            if (alpha <= 0f || width <= 0f || height <= 0f) return
            drawRoundRect(color.copy(alpha = color.alpha * alpha), Offset(x*w, y*h), androidx.compose.ui.geometry.Size(width*w, height*h), androidx.compose.ui.geometry.CornerRadius(radius.dp.toPx()))
        }
        fun line(x: Float, y: Float, endX: Float, endY: Float, color: androidx.compose.ui.graphics.Color, thickness: Float = 1f, drawn: Float = 1f) {
            if (drawn <= 0f) return
            drawLine(color, Offset(x*w,y*h), Offset((x + (endX - x) * drawn)*w, (y + (endY - y) * drawn)*h), thickness.dp.toPx(), StrokeCap.Round)
        }
        when (kind) {
            0 -> { // A sheet: cells fill row by row, the total settles, then the bar chart grows.
                rect(0f,0f,1f,1f,colors.surfaceContainer,8f)
                rect(0f,0f,1f,.2f,ink.copy(alpha=.08f),0f, alpha = step(0f,.2f))
                val grid = step(.05f,.3f)
                for (row in 1..4) line(0f,row/5f,1f,row/5f,ink.copy(alpha=.13f*grid))
                for (col in 1..3) line(col/4f,0f,col/4f,1f,ink.copy(alpha=.13f*grid))
                for (row in 1..3) {
                    val p = step(.12f+row*.1f,.42f+row*.1f)
                    rect(.04f,row*.2f+.08f,.13f*p,.035f,ink.copy(alpha=.42f), alpha = p)
                    rect(.30f,row*.2f+.08f,.10f*p,.035f,ink.copy(alpha=.25f), alpha = p)
                    rect(.55f,row*.2f+.08f,.12f*p,.035f,ink.copy(alpha=.25f), alpha = p)
                }
                rect(.75f,.8f,.25f,.2f,accent.copy(alpha=.18f),0f, alpha = step(.55f,.7f))
                for (col in 0..2) {
                    val height = (.1f+col*.13f) * step(.55f+col*.1f,.85f+col*.1f)
                    rect(.79f+col*.06f,.75f-height,.035f,height,accent)
                }
            }
            1 -> { // A document: the margin and title draw, then the lines write in.
                rect(0f,0f,.04f,step(0f,.3f),accent)
                rect(.1f,.04f,.45f*step(.15f,.45f),.13f,ink)
                for (row in 0..2) rect(.1f,.38f+row*.24f,(if(row==2) .57f else .84f)*step(.4f+row*.15f,.7f+row*.15f),.045f,ink.copy(alpha=.3f))
            }
            2 -> { // A vector image: the sun rises, the hills lift, then selection handles appear.
                rect(.05f,.04f,.90f,.92f,colors.surfaceContainer,5f, alpha = step(0f,.2f))
                val sun = step(.15f,.5f)
                drawCircle(accent.copy(alpha=.75f*sun),h*.1f*(.6f+.4f*sun),Offset(w*.66f+h*.1f,h*.28f+h*.08f*(1f-sun)))
                val hills = step(.3f,.65f)
                val lift = h*.12f*(1f-hills)
                val mountain=Path().apply { moveTo(w*.08f,h*.88f+lift);lineTo(w*.36f,h*.32f+lift);lineTo(w*.57f,h*.69f+lift);lineTo(w*.72f,h*.48f+lift);lineTo(w*.92f,h*.88f+lift);close() }
                drawPath(mountain,palette.sage.copy(alpha = hills))
                val handles = step(.7f,.9f)
                for(x in listOf(.05f,.95f)) for(y in listOf(.04f,.96f)) drawRect(ink.copy(alpha = handles),Offset(w*x-3.dp.toPx(),h*y-3.dp.toPx()),androidx.compose.ui.geometry.Size(6.dp.toPx(),6.dp.toPx()),style=Stroke(1.dp.toPx()))
            }
            3 -> { // A slide: the title enters, then the copper panel, then its circle draws.
                rect(0f,0f,.64f,1f,colors.surfaceContainer,6f, alpha = step(0f,.2f))
                val title = step(.15f,.4f)
                rect(.06f-.05f*(1f-title),.18f,.37f,.12f,ink, alpha = title)
                rect(.06f,.44f,.24f*step(.3f,.55f),.05f,ink.copy(alpha=.4f))
                rect(.06f,.62f,.31f*step(.4f,.65f),.05f,ink.copy(alpha=.4f))
                val panel = step(.45f,.75f)
                rect(.70f+.1f*(1f-panel),0f,.30f,1f,accent,6f, alpha = panel)
                val circle = step(.7f,1f)
                if (circle > 0f) drawArc(colors.background, -90f, 360f*circle, false, Offset(w*.77f,h*.2f),androidx.compose.ui.geometry.Size(w*.16f,h*.6f),style=Stroke(2.dp.toPx()))
            }
            4 -> { // A small website: the hero block grows, its text writes, then the cards stack in.
                rect(0f,0f,1f,1f,colors.surfaceContainer,8f)
                line(0f,.15f,1f,.15f,ink.copy(alpha=.15f))
                for(i in 0..2) rect(.04f+i*.04f,.06f,.016f,.026f,ink.copy(alpha=.4f), alpha = step(.05f+i*.05f,.2f+i*.05f))
                rect(.05f,.22f,.90f,.42f*step(.15f,.45f),accent)
                rect(.10f,.32f,.48f*step(.4f,.6f),.055f,colors.background)
                rect(.10f,.44f,.34f*step(.5f,.7f),.035f,colors.background.copy(alpha=.6f))
                for(i in 0..2) {
                    val p = step(.55f+i*.1f,.8f+i*.1f)
                    rect(.05f+i*.31f,.72f+.08f*(1f-p),.28f,.21f,listOf(palette.sage,palette.lilac,palette.sand)[i], alpha = p)
                }
            }
            else -> for(row in 0..2) { // A checklist: each line writes, then its check draws.
                val y=row*.35f+.06f
                rect(.13f,y+.05f,(if(row==2) .48f else .74f)*step(.05f+row*.2f,.35f+row*.2f),.05f,ink.copy(alpha=.4f))
                val check = step(.3f+row*.2f,.5f+row*.2f)
                line(.01f,y+.07f,.035f,y+.15f,accent,2f, drawn = (check/.4f).coerceAtMost(1f))
                line(.035f,y+.15f,.075f,y,accent,2f, drawn = ((check-.4f)/.6f).coerceAtLeast(0f))
            }
        }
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
