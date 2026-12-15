package com.usesenko.app.ui.chat.messages

/** What a user bubble shows and offers, from its message and the host's callbacks. */
internal object UserBubbleRules {

    /** Back-to-back user bubbles sit further apart than one following a reply. */
    fun topPaddingDp(precededByUser: Boolean): Int = if (precededByUser) 14 else 10

    const val BOTTOM_PADDING_DP = 4

    /** Share of the row a bubble may take. */
    const val MAX_WIDTH_FRACTION = 0.8f

    fun showsAttachments(imageCount: Int, nameCount: Int): Boolean = imageCount > 0 || nameCount > 0

    fun showsText(content: String): Boolean = content.isNotBlank()

    /** A queued prompt gets a withdraw button when the host can withdraw it. */
    fun showsWithdraw(isQueued: Boolean, canWithdraw: Boolean): Boolean = isQueued && canWithdraw

    /**
     * The long-press menu. Copy is always there; the rest only when the host
     * passes a callback (it passes none while a reply streams). The destructive
     * entry comes last.
     */
    fun menu(canRetry: Boolean, canEdit: Boolean, canDeleteFromHere: Boolean): List<MessageMenuItem> = buildList {
        add(MessageMenuItem.COPY)
        if (canRetry) add(MessageMenuItem.RETRY)
        if (canEdit) add(MessageMenuItem.EDIT)
        if (canDeleteFromHere) add(MessageMenuItem.DELETE_FROM_HERE)
    }
}

/**
 * A user message's attachments as tiles: images first, then files. The message
 * keeps one name list (image names first) and file URIs apart from image URIs,
 * so names are paired back up here. [U] is the URI type.
 */
internal data class UserAttachments<U>(val images: List<Image<U>>, val files: List<File<U>>) {

    /** An image tile; [caption] is its file name in the full-screen viewer. */
    data class Image<U>(val uri: U, val caption: String?)

    /** A file tile; without a [uri] (sent before files were kept) tapping it does nothing. */
    data class File<U>(val name: String, val uri: U?)

    companion object {
        /** The viewer's start after the message changed under it; null when no image is left. */
        fun viewerIndex(start: Int?, imageCount: Int): Int? =
            if (start == null || imageCount <= 0) null else start.coerceIn(0, imageCount - 1)

        fun <U> of(imageUris: List<U>, names: List<String>, fileUris: List<U>): UserAttachments<U> =
            UserAttachments(
                images = imageUris.mapIndexed { i, uri -> Image(uri, names.getOrNull(i)) },
                files = names.drop(imageUris.size).mapIndexed { i, name -> File(name, fileUris.getOrNull(i)) },
            )
    }
}

/** The glyph on a file tile, by extension (iOS fileIconName(for:)). */
internal enum class FileGlyph {
    PDF, DOCUMENT, VIDEO, AUDIO, ARCHIVE, OTHER;

    companion object {
        fun of(fileName: String): FileGlyph = when (fileName.substringAfterLast('.', "").lowercase()) {
            "pdf" -> PDF
            "doc", "docx", "pages", "txt", "log", "csv", "md", "markdown" -> DOCUMENT
            "mp4", "mov", "avi", "mkv" -> VIDEO
            "mp3", "wav", "m4a", "aac" -> AUDIO
            "zip", "tar", "gz", "7z" -> ARCHIVE
            else -> OTHER
        }
    }
}
