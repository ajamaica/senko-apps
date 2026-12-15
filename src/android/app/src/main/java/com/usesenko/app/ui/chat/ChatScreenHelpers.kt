package com.usesenko.app.ui.chat

import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.ui.text.input.TextFieldValue
import androidx.core.content.FileProvider
import com.usesenko.app.speech.correction.VoiceCorrection
import com.usesenko.app.ui.chat.core.SelectionEdit
import java.io.File

/**
 * A new, empty JPEG for the camera app to write into, and its FileProvider
 * URI. Lives under filesDir/camera-photos rather than cacheDir because MIUI can
 * clear the cache while the camera activity is still open.
 */
internal fun createCameraOutputUri(context: Context): Pair<Uri, File> {
    val folder = File(context.filesDir, "camera-photos").apply { mkdirs() }
    val photo = File(folder, "photo-${System.currentTimeMillis()}.jpg").apply { createNewFile() }
    return FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", photo) to photo
}

/** The display name a content provider reports for [uri], if any. */
internal fun getFileName(context: Context, uri: Uri): String? =
    displayNameFrom { context.contentResolver.query(uri, null, null, null, null) }

/** Null too when the provider refuses, as it does once a grant has been revoked. */
internal fun displayNameFrom(query: () -> Cursor?): String? = try {
    query()?.use { cursor ->
        val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
        if (cursor.moveToFirst() && column >= 0) cursor.getString(column) else null
    }
} catch (_: SecurityException) {
    null
}

/**
 * A model tap waiting for confirmation because the model outputs images,
 * audio or video and is a poor fit for driving an agent task. The picker
 * applies the matching selection once the user confirms.
 */
internal sealed interface PendingNonTextSelection {
    val modelDisplayName: String
    val modalityLabel: String

    /** A whole model group. */
    data class Group(
        val groupId: String,
        override val modelDisplayName: String,
        override val modalityLabel: String,
    ) : PendingNonTextSelection

    /** One member of a model group. */
    data class GroupEntry(
        val groupId: String,
        val entryId: String,
        override val modelDisplayName: String,
        override val modalityLabel: String,
    ) : PendingNonTextSelection

    /** A model entry picked directly. */
    data class Entry(
        val entryId: String,
        override val modelDisplayName: String,
        override val modalityLabel: String,
    ) : PendingNonTextSelection
}

/**
 * If going from [previous] to [next] replaced a selected span (see
 * [SelectionEdit]), hand the pair to the voice-correction recorder. The
 * recorder itself checks the user's opt-in and runs off the keystroke path.
 */
internal fun captureSelectionReplacement(
    context: Context,
    previous: TextFieldValue,
    next: TextFieldValue,
) {
    val selection = previous.selection
    if (selection.collapsed) return
    val edit = SelectionEdit.replacement(previous.text, selection.start, selection.end, next.text) ?: return
    VoiceCorrection.captureTextInputEdit(context = context, before = edit.before, after = edit.after)
}
