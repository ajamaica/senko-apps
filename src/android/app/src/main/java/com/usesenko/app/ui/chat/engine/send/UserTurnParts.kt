package com.usesenko.app.ui.chat.engine.send

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage

/** The model-facing parts of a user turn (a send, or a batch of queued prompts). */
internal object UserTurnParts {

    /** Text placed before an image so the model knows where the file is in the sandbox. */
    fun imageCaption(path: String): String = "[attached image: $path]"

    /**
     * One text part per non-empty entry of [texts], then each image (its caption
     * when [uploadPaths] has a path at its index, then its data), then the
     * attached-files block when there is one.
     */
    fun build(
        texts: List<String>,
        images: List<LLMMessage.ImagePart>,
        uploadPaths: List<String>,
        attachedFilesXml: String?,
        placeholderFor: (String?) -> String?,
    ): List<AgentContentPart> {
        val parts = mutableListOf<AgentContentPart>()
        texts.filter { it.isNotEmpty() }.mapTo(parts) { AgentContentPart.Text(it) }
        images.forEachIndexed { index, image ->
            val path = uploadPaths.getOrNull(index)
            if (path != null) parts += AgentContentPart.Text(imageCaption(path))
            parts += AgentContentPart.ImageData(image.data, image.mimeType, linuxPath = path, noVisionPlaceholder = placeholderFor(path))
        }
        attachedFilesXml?.let { parts += AgentContentPart.Text(it) }
        return parts
    }

    /** [parts] with its leading run of text parts folded into one part holding [modelText]. */
    fun withPastedBody(parts: List<AgentContentPart>, modelText: String): List<AgentContentPart> {
        val lead = parts.indexOfFirst { it !is AgentContentPart.Text }.let { if (it < 0) parts.size else it }
        return listOf(AgentContentPart.Text(modelText)) + parts.drop(lead)
    }

    /** Queued prompts' texts as one message: the non-empty ones, a blank line apart. */
    fun joinQueued(texts: List<String>): String = texts.filter { it.isNotEmpty() }.joinToString("\n\n")

    /** [text] without the markers of the pastes in [consumedIds], trimmed again. */
    fun withoutPasteMarkers(text: String, consumedIds: Set<Int>, markerFor: (Int) -> String): String =
        consumedIds.fold(text) { acc, id -> acc.replace(markerFor(id), "") }.trim()

    /** The system prompt an Anthropic OAuth provider needs: [identity] first, once. */
    fun withIdentity(identity: String, built: String?): String =
        if (built?.startsWith(identity) == true) built else identity + "\n\n" + built.orEmpty()
}
