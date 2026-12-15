package com.usesenko.app.ui.chat

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Base64
import com.usesenko.app.agent.PromptTags
import com.usesenko.app.browser.BrowserActionInput
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.tools.ToolExecutionResult
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.tools.ToolOutputText
import java.io.ByteArrayOutputStream
import java.io.File
import org.json.JSONObject

// `browser_use`: one action in the chat's browser tabs. A screenshot goes to
// the model scaled down and is kept full size as a browser artifact, as is a
// file the page handed over; both get a senko:// link in the output.

private const val MODEL_IMAGE_MAX_EDGE = 2_000
private const val MODEL_IMAGE_JPEG_QUALITY = 85
private const val GUEST_BROWSER_DIR = "/var/senko/browser"

/** Runs a `browser_use` call. Never throws: a failure is the result's `Error: <message>`. */
internal suspend fun ChatViewModel.runBrowserTool(argsJson: String): ToolExecutionResult = try {
    val input = BrowserActionInput.parse(argsJson)
    if (input == null) {
        ToolExecutionResult("Error: Invalid browser_use input", false)
    } else {
        val title = JSONObject(argsJson).optString("tool_title", "browser_use")
        val heldBefore = borrowedTabsInUse()
        val action = try { browserTabPool.execute(input) } finally { noteBorrowedTabs(heldBefore) }
        val text = StringBuilder(action.text)
        var modelImage: ByteArray? = null
        var savedPath: String? = null
        var guestPath: String? = null

        action.base64Image?.let(::decodeScreenshot)?.let { original ->
            modelImage = scaledForModel(original)
            val name = "screenshot_${System.currentTimeMillis() / 1_000}.jpg"
            saveBrowserArtifact(name, original)?.let { file ->
                savedPath = file.absolutePath
                guestPath = "$GUEST_BROWSER_DIR/$name"
                text.append(ToolOutputText.artifactLine(ToolOutputText.senkoUrl("$GUEST_BROWSER_DIR/$name")))
            }
        }
        val fetched = action.fetchedFileData
        val fetchedName = action.fetchedFileName
        if (fetched != null && fetchedName != null) {
            saveBrowserArtifact(fetchedName, fetched)
            // Added whether or not the file could be saved (spec known bug 17).
            text.append(ToolOutputText.artifactLine(ToolOutputText.senkoUrl("$GUEST_BROWSER_DIR/$fetchedName")))
        }

        ToolExecutionResult(
            output = PromptTags.neutralizeReminders(text.toString()),
            success = action.success,
            imageData = modelImage,
            imageMimeType = if (modelImage != null) "image/jpeg" else null,
            toolTitle = title,
            pageURL = action.pageURL,
            imageFilePath = savedPath ?: action.imageFilePath,
            imageLinuxPath = guestPath,
        )
    }
} catch (e: Exception) {
    ToolExecutionResult("Error: ${e.message}", false)
}

private fun decodeScreenshot(base64: String): ByteArray? = try {
    Base64.decode(base64, Base64.DEFAULT)
} catch (e: Exception) {
    AppLogger.warning(TAG, "[Browser] screenshot could not be decoded: ${e.message}")
    null
}

/** [bytes] as a JPEG whose longest edge is at most [MODEL_IMAGE_MAX_EDGE]; unchanged when within it or not an image. */
private fun scaledForModel(bytes: ByteArray): ByteArray {
    val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return bytes
    try {
        val longest = maxOf(bitmap.width, bitmap.height)
        if (longest <= MODEL_IMAGE_MAX_EDGE) return bytes
        val scale = MODEL_IMAGE_MAX_EDGE.toFloat() / longest
        val width = (bitmap.width * scale).toInt().coerceAtLeast(1)
        val height = (bitmap.height * scale).toInt().coerceAtLeast(1)
        val scaled = Bitmap.createScaledBitmap(bitmap, width, height, true)
        try {
            val out = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, MODEL_IMAGE_JPEG_QUALITY, out)
            return out.toByteArray()
        } finally {
            if (scaled !== bitmap) scaled.recycle()
        }
    } finally {
        bitmap.recycle()
    }
}

/** Saves [bytes] in the chat's browser folder; null (logged) when there is no session or the write fails. */
private fun ChatViewModel.saveBrowserArtifact(name: String, bytes: ByteArray): File? {
    val sid = activeSessionId
    if (sid.isEmpty()) {
        AppLogger.warning(TAG, "[Browser] no session to save $name in")
        return null
    }
    return try {
        val dir = File(context.filesDir, "senko-sessions/$sid/browser").apply { mkdirs() }
        File(dir, name).apply { writeBytes(bytes) }
    } catch (e: Exception) {
        AppLogger.warning(TAG, "[Browser] saving $name failed: ${e.message}")
        null
    }
}
