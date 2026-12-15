package com.usesenko.app.tools

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.sandbox.GuestPaths
import com.usesenko.app.sandbox.SandboxKernel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.URLDecoder
import java.util.concurrent.CancellationException

object ReadImageTool {
    const val NAME = "read_image"

    fun execute(argsJson: String, sessionId: String? = null, context: Context? = null): ToolExecutionResult {
        return try {
            val request = JSONObject(argsJson)
            val title = request.optString("tool_title", NAME)
            val suppliedPath = request.optString("path", "")
            if (suppliedPath.isBlank()) return unavailable("'path' is required", title)
            val guest = GuestPaths.normalize(
                if (suppliedPath.startsWith("senko://")) {
                    GuestPaths.ROOT + "/" + URLDecoder.decode(suppliedPath.removePrefix("senko://"), "UTF-8")
                } else suppliedPath,
            )
            val runtimeContext = context ?: SandboxKernel.applicationContext
                ?: return unavailable("Runtime is unavailable", title)
            val source = SandboxKernel.cachedReadFile(runtimeContext, sessionId, guest)
                ?: return unavailable("Cannot read image: $guest", title)
            if (!source.exists()) return unavailable("File not found: $guest", title)
            val decoded = BitmapFactory.decodeFile(source.absolutePath)
                ?: return unavailable("Cannot decode image: $guest", title)
            decoded.releasing { image ->
                val width = image.width
                val height = image.height
                val longestSide = maxOf(width, height)
                val bytes = if (longestSide <= 2000) {
                    encode(image)
                } else {
                    val factor = 2000f / longestSide
                    val scaled = Bitmap.createScaledBitmap(
                        image, (width * factor).toInt().coerceAtLeast(1),
                        (height * factor).toInt().coerceAtLeast(1), true,
                    )
                    if (scaled === image) encode(image) else scaled.releasing(::encode)
                }
                ToolExecutionResult(
                    output = "[$guest | ${width}x${height} | ${source.length()} bytes]",
                    success = true,
                    imageData = bytes,
                    imageMimeType = "image/jpeg",
                    toolTitle = title,
                    imageFilePath = source.absolutePath,
                )
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            ToolExecutionResult("Error reading image: ${failure.message}", false)
        }
    }

    private fun unavailable(reason: String, title: String) =
        ToolExecutionResult("Error: $reason", false, toolTitle = title)

    private fun encode(image: Bitmap): ByteArray {
        val output = ByteArrayOutputStream()
        if (!image.compress(Bitmap.CompressFormat.JPEG, 85, output)) throw IOException("Cannot encode image")
        return output.toByteArray()
    }

    private inline fun <T> Bitmap.releasing(action: (Bitmap) -> T): T {
        var primary: Throwable? = null
        try {
            return action(this)
        } catch (failure: Throwable) {
            primary = failure
            throw failure
        } finally {
            try {
                recycle()
            } catch (cleanup: Throwable) {
                if (primary == null) throw cleanup
                if (cleanup !== primary) primary.addSuppressed(cleanup)
            }
        }
    }

    fun definition() = AgentToolDefinition(
        name = NAME,
        description = "Read an image file from the Linux filesystem and return it for visual analysis. Supports PNG, JPEG, GIF, WEBP, and other common image formats. Use this to inspect generated charts, downloaded images, screenshots, or any visual output. If you natively support vision the image is returned directly for your analysis; if you do not, it is routed through a configured Vision Group that returns a text description — in that case pass a `prompt` to focus the description on what you actually need (you cannot see the pixels yourself, so this is how you 'ask' about the image). Metadata (dimensions, file size) is always included.",
        parameters = linkedMapOf(
            "tool_title" to AgentToolParam("string", "A concise summary of what this tool call does (5-10 words), shown to the user. Write it in the same language as the user. Examples: 'View generated bar chart', 'Inspect downloaded screenshot'."),
            "path" to AgentToolParam("string", "Linux path or senko:// address of the image, e.g. '/var/senko/attachments/chart.png' or 'senko://attachments/chart.png'."),
            "prompt" to AgentToolParam("string", "Optional custom instruction describing what you want to understand from the image, e.g. 'transcribe the table text', 'describe the people and their expressions', 'what error message is in this screenshot'. Most useful when you lack native vision and the image is described by a Vision Group, since it steers that description toward your question. When omitted, a generic 'describe this image in detail' instruction is used."),
        ),
        required = listOf("tool_title", "path"),
        propertyOrdering = listOf("tool_title", "path", "prompt"),
    )
}
