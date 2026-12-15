package com.usesenko.app.tools

/** Tool output with optional image and navigation metadata. Copies retain the image buffer. */
data class ToolExecutionResult(
    val output: String,
    val success: Boolean,
    val imageData: ByteArray? = null,
    val imageMimeType: String? = null,
    val toolTitle: String = "",
    val pageURL: String? = null,
    val imageFilePath: String? = null,
    val imageLinuxPath: String? = null,
    val timedOut: Boolean = false,
) {
    override fun equals(other: Any?): Boolean = when {
        this === other -> true
        other !is ToolExecutionResult -> false
        else -> output == other.output && success == other.success &&
            imageData.contentEquals(other.imageData) && imageMimeType == other.imageMimeType &&
            toolTitle == other.toolTitle && pageURL == other.pageURL &&
            imageFilePath == other.imageFilePath && imageLinuxPath == other.imageLinuxPath &&
            timedOut == other.timedOut
    }

    override fun hashCode(): Int {
        var value = output.hashCode()
        value = value * 31 + success.hashCode()
        value = value * 31 + (imageData?.contentHashCode() ?: 0)
        value = value * 31 + (imageMimeType?.hashCode() ?: 0)
        value = value * 31 + toolTitle.hashCode()
        value = value * 31 + (pageURL?.hashCode() ?: 0)
        value = value * 31 + (imageFilePath?.hashCode() ?: 0)
        value = value * 31 + (imageLinuxPath?.hashCode() ?: 0)
        return value * 31 + timedOut.hashCode()
    }
}
