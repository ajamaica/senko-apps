package com.usesenko.app.ui.chat.engine.context

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.provider.ImageBudget

/**
 * The images of one request within the provider's request size budget.
 * [ImageBudget.planRequestBudget] decides which images go (the oldest);
 * each one that goes is replaced by a note saying where the model can read
 * it again.
 */
internal object RequestImages {

    /** A tool result's image type when it does not say. */
    private const val RESULT_IMAGE_MIME = "image/jpeg"

    /** The request after the budget, and the plan when it dropped something; [messages] itself and null otherwise. */
    data class Outcome(val messages: List<LLMMessage>, val plan: ImageBudget.RequestBudgetPlan?)

    /**
     * @param spill writes an image that has no path of its own somewhere the
     *   model can read it, and returns that path (null when it cannot).
     */
    fun apply(messages: List<LLMMessage>, maxBytes: Long = ImageBudget.MAX_REQUEST_BYTES, spill: (ByteArray, String) -> String?): Outcome {
        val images = messages.flatMap { message ->
            message.contentParts.mapNotNull { part ->
                when (part) {
                    is AgentContentPart.ImageData -> ImageBudget.BudgetImage(part.data, part.linuxPath, part.mimeType)
                    is AgentContentPart.ToolResult -> part.imageData?.let {
                        ImageBudget.BudgetImage(it, part.imageLinuxPath, part.imageMimeType ?: RESULT_IMAGE_MIME)
                    }
                    else -> null
                }
            }
        }
        if (images.isEmpty()) return Outcome(messages, null)
        val plan = ImageBudget.planRequestBudget(images, maxBytes)
        if (!plan.mutated) return Outcome(messages, null)

        fun dropped(bytes: ByteArray) = ImageBudget.ImagePartId.of(bytes) in plan.droppedIds

        // Every occurrence of a dropped byte array names the path of its last occurrence: that
        // occurrence's own linux path, else a spillover written for it.
        val lastSeen = LinkedHashMap<ImageBudget.ImagePartId, ImageBudget.BudgetImage>()
        for (image in images) {
            val id = ImageBudget.ImagePartId.of(image.data)
            if (id in plan.droppedIds) lastSeen[id] = image
        }
        val notes = lastSeen.mapValues { (_, image) -> ImageBudget.elidedImagePlaceholder(image.linuxPath ?: spill(image.data, image.mimeType)) }
        fun note(bytes: ByteArray) = notes.getValue(ImageBudget.ImagePartId.of(bytes))

        val out = messages.map { message ->
            if (message.contentParts.none { part -> imageOf(part)?.let(::dropped) == true }) return@map message
            message.copy(
                contentParts = message.contentParts.map { part ->
                    when {
                        part is AgentContentPart.ImageData && dropped(part.data) ->
                            AgentContentPart.Text(note(part.data))
                        part is AgentContentPart.ToolResult && part.imageData != null && dropped(part.imageData) -> {
                            val text = note(part.imageData)
                            part.copy(
                                content = part.content + (if (part.content.isNotEmpty()) "\n" else "") + text,
                                imageData = null,
                                imageMimeType = null,
                            )
                        }
                        else -> part
                    }
                },
            )
        }
        return Outcome(out, plan)
    }

    private fun imageOf(part: AgentContentPart): ByteArray? = when (part) {
        is AgentContentPart.ImageData -> part.data
        is AgentContentPart.ToolResult -> part.imageData
        else -> null
    }
}
