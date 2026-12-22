package com.usesenko.app.ui.chat

import android.net.Uri
import android.util.Log
import com.usesenko.app.agent.PromptTags
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.MediaRef
import com.usesenko.app.provider.ImageBudget
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.actions.AttachmentFiles
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.flow.update

// What the composer hands to a send besides its text: long pastes kept out of
// the text field, attached files, and the stored parts built from them.

// ── Pasted text ─────────────────────────────────────────────────────────

/** Keeps [text] out of the composer behind a new `[Pasted#N]` marker, which it returns. */
fun ChatViewModel.stashPastedText(text: String): String {
    val entry = PastedText(nextPasteId, text)
    nextPasteId += 1
    _pastedTexts.update { it + entry }
    return entry.placeholder
}

/** Forgets paste [id]; its number is not given out again. */
fun ChatViewModel.removePastedText(id: Int) {
    _pastedTexts.update { buffer -> buffer.filterNot { it.id == id } }
}

/**
 * Turns a very long paste into a text file attachment. Null when the file
 * cannot be written, so the caller keeps the paste as text.
 */
fun ChatViewModel.stashPastedTextAsFile(text: String): InputAttachment? = try {
    val dir = File(context.cacheDir, "pasted_text").apply { mkdirs() }
    val stamp = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())
    val file = File(dir, "Pasted_$stamp-${UUID.randomUUID().toString().take(8)}.txt")
    file.writeText(text, Charsets.UTF_8)
    InputAttachment(
        fileName = file.name,
        uri = Uri.fromFile(file),
        mimeType = PastedMedia.MIME,
        kind = InputAttachment.Kind.DOCUMENT,
    ).also { addAttachment(it) }
} catch (e: Exception) {
    Log.w(TAG, "stashPastedTextAsFile failed: ${e.message}")
    null
}

/**
 * Writes each `[Pasted#N]` block of [text] to its own media file and returns
 * the parts to store. Null when [text] holds no marker of a buffered paste.
 */
internal fun ChatViewModel.buildPastedParts(
    text: String,
    sessionId: String,
    pastedTexts: List<PastedText> = _pastedTexts.value,
): ChatViewModel.PastedParts? {
    val (chunks, consumed) = splitPastePlaceholders(text, pastedTexts)
    if (consumed.isEmpty()) return null
    val bodies = pastedTexts.associate { it.id to PromptTags.neutralizeUserText(it.text) }
    val parts = mutableListOf<String>()
    val modelText = StringBuilder()
    val names = mutableListOf<String>()
    val uris = mutableListOf<Uri>()
    for (chunk in chunks) {
        when (chunk) {
            is PasteChunk.Text -> {
                parts += textPartJson(chunk.value)
                modelText.append(chunk.value)
            }
            is PasteChunk.Pasted -> {
                val body = bodies[chunk.id] ?: continue
                val fallbackName = PastedMedia.fileNameFor(chunk.id)
                val ref = try {
                    mediaStore.saveMedia(body.toByteArray(Charsets.UTF_8), PastedMedia.MIME, sessionId, fallbackName)
                } catch (e: Exception) {
                    Log.w(TAG, "buildPastedParts: paste ${chunk.id} kept inline: ${e.message}")
                    null
                }
                if (ref == null) {
                    parts += textPartJson(body)
                } else {
                    parts += AttachmentFiles.mediaRefPart(ref, null, ::escapeJson)
                    names += ref.originalFileName ?: fallbackName
                    uris += mediaFileUri(ref)
                }
                modelText.append(body)
            }
        }
    }
    return ChatViewModel.PastedParts(parts, modelText.toString(), names, uris, consumed)
}

/**
 * The stored parts of a user message: [bodyPartsJson] (or a text part for
 * [text]), then the media parts, then the attached-files block.
 */
internal fun ChatViewModel.buildUserPartsJson(
    text: String,
    mediaRefPartsJson: List<String>,
    attachedFilesXml: String? = null,
    bodyPartsJson: List<String>? = null,
): String {
    val parts = mutableListOf<String>()
    when {
        bodyPartsJson != null -> parts += bodyPartsJson
        text.isNotEmpty() || mediaRefPartsJson.isEmpty() -> parts += textPartJson(text)
    }
    parts += mediaRefPartsJson
    attachedFilesXml?.let { parts += textPartJson(it) }
    return parts.joinToString(separator = ",", prefix = "[", postfix = "]")
}

private fun ChatViewModel.textPartJson(value: String): String = "{\"type\":\"text\",\"value\":" + escapeJson(value) + "}"

private fun ChatViewModel.mediaFileUri(ref: MediaRef): Uri = Uri.fromFile(File(mediaStore.mediaBaseDir, ref.relativePath))

// ── Attachments ─────────────────────────────────────────────────────────

/**
 * Attaches a file another app shared. The staged file is copied first,
 * because the caller wipes the staging folder right after.
 */
fun ChatViewModel.addAttachmentFromStagedShare(file: File): InputAttachment? {
    if (!file.exists()) return null
    val mime = AttachmentFiles.platformMimeFor(file.name) ?: "application/octet-stream"
    val kind = if (mime.startsWith("image/")) InputAttachment.Kind.IMAGE else InputAttachment.Kind.DOCUMENT
    val copy = try {
        val inbound = File(context.cacheDir, "share_inbound").apply { mkdirs() }
        file.copyTo(File(inbound, "${UUID.randomUUID()}-${file.name}"), overwrite = true)
    } catch (e: Exception) {
        Log.w(TAG, "addAttachmentFromStagedShare: copy failed: ${e.message}")
        return null
    }
    val attachment = InputAttachment(fileName = file.name, uri = Uri.fromFile(copy), mimeType = mime, kind = kind)
    addAttachment(attachment)
    return attachment
}

/**
 * Persists every attachment of a send: media copies for the chat, copies in
 * the session's uploads folder for the sandbox, image bytes for the model,
 * and the inventory block that tells the model where the files are.
 */
internal fun ChatViewModel.prepareUserAttachments(
    attachments: List<InputAttachment>,
    sessionId: String,
): ChatViewModel.PreparedAttachments {
    val sentAt = Date()
    val uploadsDir = AttachmentFiles.uploadsDir(context.filesDir, sessionId).apply { mkdirs() }
    val images = ImageBatch()
    val fileNames = mutableListOf<String>()
    val fileMediaParts = mutableListOf<String>()
    val fileUris = mutableListOf<Uri>()
    val uploads = mutableListOf<AttachmentFiles.Upload>()

    for (attachment in attachments) {
        if (attachment.isImage) {
            addImage(attachment, sessionId, uploadsDir, images, uploads)
        } else {
            fileNames += attachment.fileName
            val copy = copyToUploads(attachment, uploadsDir) ?: continue
            val ref = try {
                copy.inputStream().use { mediaStore.saveMediaStreamed(it, attachment.mimeType, sessionId, attachment.fileName) }
            } catch (e: Exception) {
                Log.w(TAG, "prepareUserAttachments: media copy of ${attachment.fileName} failed: ${e.message}")
                null
            }
            if (ref != null) {
                fileMediaParts += AttachmentFiles.mediaRefPart(ref, null, ::escapeJson)
                fileUris += mediaFileUri(ref)
            }
            uploads += AttachmentFiles.Upload(AttachmentFiles.sandboxPath(copy), copy.length())
        }
    }
    if (images.parts.isNotEmpty()) applyImageBudget(images)

    return ChatViewModel.PreparedAttachments(
        imageParts = images.parts,
        imageUris = images.uris,
        attachmentNames = images.names + fileNames,
        mediaRefPartsJson = images.mediaParts + fileMediaParts,
        imageUploadPaths = images.uploadPaths,
        attachedFilesXml = AttachmentFiles.inventory(uploads, sentAt),
        nonImageUris = fileUris,
    )
}

/** The image side of a send, kept in step so the budget can cut all lists together. */
private class ImageBatch {
    var parts = mutableListOf<LLMMessage.ImagePart>()
    var uris = mutableListOf<Uri>()
    var names = mutableListOf<String>()
    var mediaParts = mutableListOf<String>()
    var uploadPaths = mutableListOf<String>()
}

private fun ChatViewModel.addImage(
    attachment: InputAttachment,
    sessionId: String,
    uploadsDir: File,
    images: ImageBatch,
    uploads: MutableList<AttachmentFiles.Upload>,
) {
    val original = try {
        context.contentResolver.openInputStream(attachment.uri)?.use { it.readBytes() }
    } catch (e: Exception) {
        Log.w(TAG, "prepareUserAttachments: cannot read ${attachment.fileName}: ${e.message}")
        null
    } ?: return
    val ref = try {
        mediaStore.saveMedia(original, attachment.mimeType, sessionId, attachment.fileName)
    } catch (e: Exception) {
        Log.w(TAG, "prepareUserAttachments: cannot store ${attachment.fileName}: ${e.message}")
        return
    }
    val forModel = AttachmentFiles.modelImageBytes(original, attachment.mimeType)
    val sandboxPath = try {
        val target = AttachmentFiles.unusedFile(uploadsDir, AttachmentFiles.safeName(attachment.fileName))
        target.writeBytes(original)
        uploads += AttachmentFiles.Upload(AttachmentFiles.sandboxPath(target), target.length())
        AttachmentFiles.sandboxPath(target)
    } catch (e: Exception) {
        Log.w(TAG, "prepareUserAttachments: no sandbox copy of ${attachment.fileName}: ${e.message}")
        null
    }
    sandboxPath?.let { images.uploadPaths += it }
    images.parts += LLMMessage.ImagePart(forModel, attachment.mimeType, linuxPath = sandboxPath)
    images.uris += mediaFileUri(ref)
    images.names += attachment.fileName
    images.mediaParts += AttachmentFiles.mediaRefPart(ref, sandboxPath, ::escapeJson)
}

/** Streams [attachment] into the uploads folder; null (and no partial file) on failure. */
private fun ChatViewModel.copyToUploads(attachment: InputAttachment, uploadsDir: File): File? {
    val target = AttachmentFiles.unusedFile(uploadsDir, AttachmentFiles.safeName(attachment.fileName))
    val copied = try {
        context.contentResolver.openInputStream(attachment.uri)?.use { input ->
            target.outputStream().use { output -> input.copyTo(output) }
        } != null
    } catch (e: Exception) {
        Log.w(TAG, "prepareUserAttachments: cannot copy ${attachment.fileName}: ${e.message}")
        false
    }
    if (!copied) {
        target.delete()
        return null
    }
    return target
}

/** Fits the images under the per-message budget; dropped images go from the tail. */
private fun ChatViewModel.applyImageBudget(images: ImageBatch) {
    val result = ImageBudget.applyMessageBudget(images.parts.map { it.data })
    val keep = result.keptBytes.size
    images.parts = images.parts.take(keep).mapIndexedTo(mutableListOf()) { i, part ->
        val bytes = result.keptBytes[i]
        if (bytes === part.data) part else part.copy(data = bytes, mimeType = "image/jpeg")
    }
    images.uris = images.uris.take(keep).toMutableList()
    images.names = images.names.take(keep).toMutableList()
    images.mediaParts = images.mediaParts.take(keep).toMutableList()
    images.uploadPaths = images.uploadPaths.take(keep).toMutableList()
    if (result.mutated) _imageBudgetEvent.tryEmit(result)
}
