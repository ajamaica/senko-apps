package com.usesenko.app.browser

/** Text and optional media returned by a browser action. */
data class BrowserActionResult(
    val text: String,
    val success: Boolean = true,
    val base64Image: String? = null,
    val imageFilePath: String? = null,
    val fetchedFileData: ByteArray? = null,
    val fetchedFileName: String? = null,
    val pageURL: String? = null,
    val tabId: Int? = null,
) {
    companion object {
        fun error(message: String) = BrowserActionResult(text = "Error: $message", success = false)
    }
}
