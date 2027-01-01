package com.usesenko.app.decks

import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoDialogCard
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.usesenko.app.ui.direction.physicalPosition

/** Popups and dialogs are their own windows, so the root's testTagsAsResourceId does not reach them: each opts in. */
internal val SlidesPopupTags = Modifier.semantics { testTagsAsResourceId = true }

val LocalDeckHinges = staticCompositionLocalOf { emptyList<DeckLayout.Rect>() }
/**
 * The Slides dialogs' window: the system Dialog, laid out inside the part of the screen clear of a fold's hinge
 * ([LocalDeckHinges]), so a dialog never sits across the fold.
 */
// style: exception (System alerts, menus and lists: wraps the system Dialog window, placed clear of a fold's hinge)
@Composable internal fun DeckDialog(onDismissRequest: () -> Unit,properties: DialogProperties = DialogProperties(usePlatformDefaultWidth=false),content: @Composable BoxScope.() -> Unit) {
    val density=LocalDensity.current;val hinges=LocalDeckHinges.current
    Dialog(onDismissRequest,DialogProperties(dismissOnBackPress=properties.dismissOnBackPress,dismissOnClickOutside=properties.dismissOnClickOutside,securePolicy=properties.securePolicy,usePlatformDefaultWidth=false,decorFitsSystemWindows=false)) {
        BoxWithConstraints(Modifier.fillMaxSize().imePadding().then(SlidesPopupTags)) {
            val safe=DeckLayout.safeRegion(with(density) {maxWidth.roundToPx()},with(density) {maxHeight.roundToPx()},hinges)
            Box(Modifier.physicalPosition {IntOffset(safe.left,safe.top)}.size(with(density) {safe.width.toDp()},with(density) {safe.height.toDp()}).safeDrawingPadding(),content=content)
        }
    }
}

/** A Style dialog ([SenkoDialogCard]: title, text, [content], icon actions) in the hinge-safe [DeckDialog] window. */
// style: exception (Style composition: composes SenkoDialogCard in the hinge-safe window; draws no control look of its own)
@Composable internal fun DeckAlertDialog(
    onDismissRequest: () -> Unit, title: String?, text: String?, actions: List<SenkoDialogAction>, modifier: Modifier = Modifier,
    content: (@Composable () -> Unit)? = null,
) {
    DeckDialog(onDismissRequest) {
        SenkoDialogCard(title, text, actions, Modifier.align(Alignment.Center).padding(SenkoSpace.s24).then(modifier), content)
    }
}
