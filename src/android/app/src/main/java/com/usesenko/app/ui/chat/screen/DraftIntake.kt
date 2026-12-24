package com.usesenko.app.ui.chat.screen

import com.usesenko.app.ui.chat.InputAttachment

/**
 * Text and files arriving in the composer from outside it: a draft moved from another chat, a
 * share from another app, the pickers and the camera.
 */
internal object DraftIntake {

    /** Pickers keep at most this many items per launch (Android's photo picker caps there too). */
    const val PICK_LIMIT = 50

    /** A moved draft goes on its own line after whatever was typed; an empty one changes nothing. */
    fun withMovedText(current: String, moved: String): String? = when {
        moved.isEmpty() -> null
        current.isEmpty() -> moved
        else -> "$current\n$moved"
    }

    /** A suggestion's prompt goes out by itself only with a model to answer it and the app unlocked. */
    fun sendsOnArrival(sendOnArrival: Boolean, modelAvailable: Boolean, unlocked: Boolean): Boolean =
        sendOnArrival && modelAvailable && unlocked

    /** One step of sending a moved draft. */
    sealed interface SendStep<out A> {
        data class Attach<A>(val attachment: A) : SendStep<A>
        data class Note(val note: String) : SendStep<Nothing>
        data class Send(val text: String) : SendStep<Nothing>
    }

    /** What the turn carries goes in before the text is sent, which takes it all with it. */
    fun <A> sendSteps(attachments: List<A>, sourceNote: String?, text: String): List<SendStep<A>> =
        attachments.map { SendStep.Attach(it) } + listOfNotNull(sourceNote?.let(SendStep<Nothing>::Note)) + SendStep.Send(text)

    /** One shared item: text for the composer, or a staged file's name. */
    sealed interface Shared {
        data class Text(val value: String) : Shared
        data class File(val name: String) : Shared
    }

    /**
     * Shared text joins the draft line by line; a link gets a trailing space so typing continues
     * after it. [onText] sees the draft after each text item, [onFile] each file, in share order.
     */
    fun takeShare(draft: String, items: List<Shared>, onText: (String) -> Unit, onFile: (String) -> Unit): String =
        items.fold(draft) { text, item ->
            when (item) {
                is Shared.Text -> {
                    val link = item.value.startsWith("http://") || item.value.startsWith("https://")
                    val joined = (if (text.isEmpty()) "" else "$text\n") + item.value + (if (link) " " else "")
                    onText(joined)
                    joined
                }
                is Shared.File -> {
                    onFile(item.name)
                    text
                }
            }
        }

    /** A picked item before it becomes an [InputAttachment]. */
    data class Picked(val fileName: String, val mimeType: String, val kind: InputAttachment.Kind)

    /**
     * Photos & Videos: the type defaults to JPEG; videos travel as documents (the vision pipeline
     * takes images only) so tools still get their bytes.
     */
    fun media(mimeType: String?, displayName: String?): Picked {
        val type = mimeType ?: "image/jpeg"
        val video = type.startsWith("video/")
        return Picked(
            fileName = displayName ?: if (video) "video.mp4" else "image.jpg",
            mimeType = type,
            kind = if (video) InputAttachment.Kind.DOCUMENT else InputAttachment.Kind.IMAGE,
        )
    }

    /** Files: anything goes; only images ride as images. */
    fun file(mimeType: String?, displayName: String?): Picked {
        val type = mimeType ?: "application/octet-stream"
        return Picked(
            fileName = displayName ?: "file",
            mimeType = type,
            kind = if (type.startsWith("image/")) InputAttachment.Kind.IMAGE else InputAttachment.Kind.DOCUMENT,
        )
    }

    /** Picks above [PICK_LIMIT] are trimmed, with a toast. */
    fun overLimit(count: Int): Boolean = count > PICK_LIMIT

    enum class CameraOutcome { NOTHING_PENDING, KEEP, DISCARD }

    /** Some cameras report CANCELED after writing the photo, or OK before it is flushed: trust the file. */
    fun camera(hasPendingUri: Boolean, hasPendingFile: Boolean, fileExists: Boolean, fileLength: Long): CameraOutcome = when {
        !hasPendingUri || !hasPendingFile -> CameraOutcome.NOTHING_PENDING
        fileExists && fileLength > 0 -> CameraOutcome.KEEP
        else -> CameraOutcome.DISCARD
    }

    enum class ChipOpen { GALLERY, FILE_PREVIEW, SYSTEM_VIEWER }

    /**
     * A composer chip opens images in the gallery, our own file:// copies in the in-app preview
     * (ACTION_VIEW on a file:// URI throws), and foreign content:// URIs in the system viewer.
     */
    fun chipOpen(isImage: Boolean, scheme: String?, fileExists: Boolean): ChipOpen = when {
        isImage -> ChipOpen.GALLERY
        scheme == "file" && fileExists -> ChipOpen.FILE_PREVIEW
        else -> ChipOpen.SYSTEM_VIEWER
    }

    /** The composer's image chips for the gallery, and where a tap on [tappedId] starts. */
    fun <T> chipGallery(chips: List<T>, isImage: (T) -> Boolean, id: (T) -> String, tappedId: String): Pair<List<T>, Int> {
        val images = chips.filter(isImage)
        return images to images.indexOfFirst { id(it) == tappedId }.coerceAtLeast(0)
    }
}
