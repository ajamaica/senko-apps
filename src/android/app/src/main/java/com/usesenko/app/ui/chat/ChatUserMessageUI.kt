package com.usesenko.app.ui.chat

import android.net.Uri
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.DisableSelection
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import coil.compose.AsyncImage
import com.usesenko.app.R
import com.usesenko.app.ui.chat.messages.*
import com.usesenko.app.ui.components.*
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.direction.contentDirectedParagraphs
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import com.usesenko.app.ui.theme.rememberSenkoHaptics
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.theme.SenkoIconSize

/*
 * The user's side of the conversation: a trailing bubble (iOS tertiarySystemFill,
 * 18 dp corners) with its attachments stacked above it, and the long-press menu.
 * The decisions (spacing, which actions, attachment pairing, file glyphs) live in
 * ui/chat/messages; this file only lays them out.
 */

/** Corner radius of the text bubble, also used by the queued bubble's dashed outline. */
private val BubbleCorner = 18.dp

/** Side of an attachment tile (iOS UserAttachmentList). */
private val AttachmentTile = 64.dp

/** iOS systemRed, the withdraw glyph on a queued prompt. */
// style: exception (Chat content: the withdraw glyph on a queued message)
private val WithdrawRed = Color(0xFFFF3B30)

/**
 * One user message. Long-press anywhere on it (text or attachments) opens the
 * menu; a callback left null hides its entry (the chat passes null for Retry,
 * Edit and Delete while a reply streams, since they rewrite the turn).
 *
 * @param precededByUser this bubble directly follows another user bubble, so it
 *   gets a larger gap above.
 * @param onWithdraw takes a queued prompt back; shown only while queued.
 */
@Composable
internal fun UserMessageBubble(
    message: ChatMessage,
    precededByUser: Boolean = false,
    onCopy: () -> Unit = {},
    onRetry: (() -> Unit)? = {},
    onEdit: (() -> Unit)? = null,
    onDeleteFromHere: (() -> Unit)? = null,
    onWithdraw: (() -> Unit)? = null,
    onPreviewFile: (Uri, String) -> Unit = { _, _ -> },
) {
    var menuOpen by remember { mutableStateOf(false) }
    val haptics = rememberSenkoHaptics()
    val topGap = UserBubbleRules.topPaddingDp(precededByUser).dp

    BoxWithConstraints(Modifier.fillMaxWidth().padding(top = topGap, bottom = UserBubbleRules.BOTTOM_PADDING_DP.dp)) {
        val widthCap = maxWidth * UserBubbleRules.MAX_WIDTH_FRACTION
        Row(Modifier.fillMaxWidth()) {
            Spacer(Modifier.weight(1f).widthIn(min = 60.dp))
            // The gesture sits on the menu's anchor so the menu opens against the
            // bubble. detectTapGestures (unlike combinedClickable) has no built-in
            // haptic, hence the explicit one.
            val longPress = Modifier.pointerInput(message.id) {
                detectTapGestures(onLongPress = {
                    haptics.longPress()
                    menuOpen = true
                })
            }
            Box(Modifier.widthIn(max = widthCap).then(longPress)) {
                Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    if (UserBubbleRules.showsAttachments(message.imageUris.size, message.attachmentNames.size)) {
                        UserAttachmentList(
                            imageUris = message.imageUris,
                            allFileNames = message.attachmentNames,
                            nonImageUris = message.attachmentUris,
                            onPreviewFile = onPreviewFile,
                        )
                    }
                    if (UserBubbleRules.showsText(message.content)) {
                        BubbleTextRow(message, withdraw = onWithdraw.takeIf { UserBubbleRules.showsWithdraw(message.isQueued, it != null) })
                    }
                }
                val menuWidth = MessageMenus.widthDp(LocalConfiguration.current.screenWidthDp).dp
                SenkoMenu(
                    expanded = menuOpen,
                    onDismissRequest = { menuOpen = false },
                    offset = DpOffset(0.dp, MessageMenus.OFFSET_Y_DP.dp),
                    alignEnd = true,
                    modifier = Modifier.widthIn(max = menuWidth),
                    minWidth = menuWidth,
                ) {
                    val actions = mapOf(
                        MessageMenuItem.COPY to onCopy,
                        MessageMenuItem.RETRY to onRetry,
                        MessageMenuItem.EDIT to onEdit,
                        MessageMenuItem.DELETE_FROM_HERE to onDeleteFromHere,
                    )
                    UserBubbleRules.menu(onRetry != null, onEdit != null, onDeleteFromHere != null).forEach { item ->
                        MessageMenuEntry(item) {
                            menuOpen = false
                            actions[item]?.invoke()
                        }
                    }
                }
            }
        }
    }
}

/**
 * The text bubble, and beside it the withdraw button of a queued prompt. A
 * queued prompt is drawn as an outline (dashed, no fill, dimmed text).
 */
@Composable
private fun BubbleTextRow(message: ChatMessage, withdraw: (() -> Unit)?) {
    val queued = message.isQueued
    val dimmed = ChatColors.secondaryText
    val fill = ChatColors.userBubble
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        val shape = RoundedCornerShape(BubbleCorner)
        val outline = if (queued) Modifier.drawBehind {
            val corner = BubbleCorner.toPx()
            drawRoundRect(
                color = dimmed.copy(alpha = 0.5f),
                cornerRadius = CornerRadius(corner, corner),
                style = Stroke(
                    width = 1.5.dp.toPx(),
                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(6.dp.toPx(), 4.dp.toPx()), 0f),
                ),
            )
        // style: exception (Chat content: the user's message bubble outline)
        } else Modifier.border(1.dp, ChatColors.toolBorder, shape)
        // With a withdraw button beside it the bubble may shrink, so the button
        // is never pushed off the 80% cap.
        val sizing = if (withdraw != null) Modifier.weight(1f, fill = false) else Modifier
        // The chat list is one big selection container; a user bubble opts out so
        // long-press opens its menu instead of starting a selection (a selection
        // left over a row that Retry then removes crashed the selection toolbar).
        DisableSelection {
            // Pasted log dumps can be huge; the guard collapses them like long replies.
            LargeContentGuard(content = message.content, isStreaming = false, stableKey = "user:${message.id}") {
                // Each paragraph reads in its own direction (an English line in an Arabic UI stays LTR); the bubble
                // itself stays on the trailing side.
                val direction = LocalLayoutDirection.current
                val directed = remember(message.content, direction) { contentDirectedParagraphs(message.content, direction) }
                // The shown text drops the newlines (one ParagraphStyle per paragraph): accessibility and tests read
                // the message as written instead.
                Box(
                    sizing
                        .background(if (queued) Color.Transparent else fill, shape)
                        .clip(shape)
                        .then(outline)
                        .clearAndSetSemantics { text = AnnotatedString(message.content) }
                        .padding(horizontal = 14.dp, vertical = 8.dp),
                ) {
                    Text(
                        text = directed,
                        color = if (queued) dimmed else MaterialTheme.colorScheme.onSurface,
                        // style: exception (Chat content: the user's message text)
                        style = MaterialTheme.typography.bodyMedium.copy(fontSize = 16.5.sp),
                    )
                }
            }
        }
        if (withdraw != null) {
            // 44 dp: Material's minimum target, reachable next to the keyboard.
            // style: exception (Chat content: a queued message's withdraw control in its row, in its own withdraw red)
            IconButton(onClick = withdraw, modifier = Modifier.size(44.dp)) {
                Icon(
                    imageVector = Icons.Filled.Cancel,
                    contentDescription = stringResource(R.string.chat_queued_withdraw),
                    tint = WithdrawRed,
                    modifier = Modifier.size(SenkoIconSize.large),
                )
            }
        }
    }
}

/** One entry of a message long-press menu: icon + label, the destructive one in the error colour. */
@Composable
internal fun MessageMenuEntry(item: MessageMenuItem, onClick: () -> Unit) {
    val danger = MessageIcons.menuIsDestructive(item)
    SenkoMenuItem(stringResource(MessageIcons.menuLabel(item)), onClick = onClick, icon = MessageIcons.menuIcon(item), tone = if (danger) SenkoMenuTone.Destructive else SenkoMenuTone.Default)
}
/**
 * A message's attachments as 64 dp tiles in a trailing FlowRow (iOS
 * UserAttachmentList): image thumbnails open the swipeable viewer, file tiles
 * open the file preview when the file was kept.
 *
 * @param allFileNames image names first (one per [imageUris] entry), then file names.
 * @param nonImageUris the files' URIs, in the same order as their names.
 * @param alignment the side the tiles sit on: the end for the person's own message, the start for someone else's
 *   (a group chat).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun UserAttachmentList(
    imageUris: List<Uri>,
    allFileNames: List<String>,
    nonImageUris: List<Uri> = emptyList(),
    alignment: Alignment.Horizontal = Alignment.End,
    onPreviewFile: (Uri, String) -> Unit = { _, _ -> },
) {
    val tiles = UserAttachments.of(imageUris, allFileNames, nonImageUris)
    var viewerStart by remember { mutableStateOf<Int?>(null) }
    FlowRow(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(6.dp, alignment),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        tiles.images.forEachIndexed { index, image ->
            ImageTile(image.uri) { viewerStart = index }
        }
        tiles.files.forEach { file ->
            FileTile(file.name) { file.uri?.let { uri -> onPreviewFile(uri, file.name) } }
        }
    }
    // The message can change under an open viewer, so the stored index may be past the end.
    UserAttachments.viewerIndex(viewerStart, tiles.images.size)?.let { start ->
        ImageGalleryViewer(
            items = tiles.images.map { ImageGalleryItem(model = it.uri, caption = it.caption) },
            startIndex = start,
            onDismiss = { viewerStart = null },
        )
    }
}

@Composable
private fun ImageTile(uri: Uri, onOpen: () -> Unit) {
    // style: exception (Chat content: an image tile in a sent message)
    val corner = RoundedCornerShape(8.dp)
    AsyncImage(
        model = uri,
        contentDescription = stringResource(R.string.chat_image_attachment),
        contentScale = ContentScale.Crop,
        modifier = Modifier
            .size(AttachmentTile)
            .clip(corner)
            .background(ChatColors.secondaryBg)
            // style: exception (Chat content: an image tile in a sent message)
            .border(0.5.dp, ChatColors.thumbnailBorder, corner)
            .clickable(onClick = onOpen),
    )
}

/** A file attachment: its type glyph over a two-line name. */
@Composable
private fun FileTile(name: String, onClick: () -> Unit) {
    Column(
        modifier = Modifier
            .size(AttachmentTile)
            // style: exception (Chat content: a file tile in a sent message)
            .clip(RoundedCornerShape(8.dp))
            .background(ChatColors.secondaryBg)
            .clickable(onClick = onClick)
            .padding(horizontal = 4.dp, vertical = 6.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(
            imageVector = MessageIcons.file(FileGlyph.of(name)),
            contentDescription = null,
            tint = ChatColors.secondaryText,
            modifier = Modifier.size(SenkoIconSize.control).weight(1f, fill = false),
        )
        Spacer(Modifier.height(2.dp))
        Text(
            text = name,
            // style: exception (Chat content: a file tile in a sent message)
            fontSize = 9.sp,
            // style: exception (Chat content: a file tile in a sent message)
            lineHeight = 11.sp,
            color = ChatColors.primaryText,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            textAlign = TextAlign.Center,
        )
    }
}
