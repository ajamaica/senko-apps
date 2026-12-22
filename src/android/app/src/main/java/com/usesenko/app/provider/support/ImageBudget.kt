package com.usesenko.app.provider

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.usesenko.app.logging.AppLogger
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest

object ImageBudget {
    const val MAX_PER_IMAGE_BYTES = 5L * 1024 * 1024
    const val MAX_TOTAL_BYTES = 25L * 1024 * 1024
    const val MAX_REQUEST_BYTES = MAX_TOTAL_BYTES
    /** One request's pictures to Senko's own model, within what its server takes. */
    const val MAX_SENKO_REQUEST_BYTES = 8L * 1024 * 1024
    const val MAX_EDGE_PX = 2000
    const val JPEG_QUALITY = 80

    fun compressBytes(input: ByteArray, maxEdge: Int = MAX_EDGE_PX, q: Int = JPEG_QUALITY): ByteArray {
        if (input.isEmpty()) return input
        return try {
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(input, 0, input.size, options)
            if (options.outWidth <= 0 || options.outHeight <= 0) return input
            var sample = 1
            while (options.outWidth / sample > maxEdge * 2 || options.outHeight / sample > maxEdge * 2) sample *= 2
            options.inJustDecodeBounds = false
            options.inSampleSize = sample
            val decoded = BitmapFactory.decodeByteArray(input, 0, input.size, options) ?: return input
            val longest = maxOf(decoded.width, decoded.height)
            val image = if (longest > maxEdge) {
                val ratio = maxEdge.toFloat() / longest
                Bitmap.createScaledBitmap(decoded, (decoded.width * ratio).toInt().coerceAtLeast(1),
                    (decoded.height * ratio).toInt().coerceAtLeast(1), true)
            } else decoded
            val output = ByteArrayOutputStream()
            image.compress(Bitmap.CompressFormat.JPEG, q.coerceIn(1, 100), output)
            image.recycle()
            if (image !== decoded) decoded.recycle()
            output.toByteArray()
        } catch (error: Throwable) {
            AppLogger.warning("ImageBudget", "compressBytes failed (${input.size}B → keeping original): ${error.message}")
            input
        }
    }

    fun compressUnderBudget(input: ByteArray, targetMaxBytes: Long = MAX_PER_IMAGE_BYTES): ByteArray {
        if (input.size.toLong() <= targetMaxBytes) return input
        var best = input
        val attempts = listOf(2000 to 80, 1600 to 75, 1280 to 70, 1024 to 65, 896 to 55, 768 to 50, 640 to 45)
        for ((edge, quality) in attempts) {
            val candidate = compressBytes(input, edge, quality)
            if (candidate.size < best.size) best = candidate
            if (best.size.toLong() <= targetMaxBytes) {
                AppLogger.info("ImageBudget", "compressUnderBudget hit: ${input.size}B → ${best.size}B (edge=$edge q=$quality)")
                return best
            }
        }
        AppLogger.warning("ImageBudget", "compressUnderBudget exhausted ladder: ${input.size}B → ${best.size}B (target=${targetMaxBytes}B)")
        return best
    }

    data class BudgetResult(val keptBytes: List<ByteArray>, val compressedCount: Int, val droppedCount: Int, val totalBytes: Long) {
        val mutated: Boolean get() = compressedCount > 0 || droppedCount > 0
    }

    fun applyMessageBudget(bytesIn: List<ByteArray>): BudgetResult {
        var compressed = 0
        val candidates = bytesIn.asSequence().map { bytes ->
            compressUnderBudget(bytes).also { if (it.size < bytes.size) compressed++ }
        }
        val packed = ImageBudgetPlanner.pack(candidates, MAX_TOTAL_BYTES) { it.size.toLong() }
        val result = BudgetResult(packed.kept, compressed, packed.droppedPositions.size, packed.keptBytes)
        if (result.mutated) AppLogger.info("ImageBudget", "applyMessageBudget: in=${bytesIn.size} kept=${result.keptBytes.size} compressed=$compressed dropped=${result.droppedCount} total=${result.totalBytes}B")
        return result
    }

    /**
     * Names one image array instance (not its content) while a request is assembled. Each array gets a
     * number of its own the first time it is named, kept for as long as the array lives: two arrays never
     * share one, even when their identity hashes are equal (an array's `equals` and `hashCode` are its
     * identity, so the weak map tells such arrays apart).
     */
    @JvmInline
    value class ImagePartId(val identity: Int) {
        companion object {
            private val numbers = java.util.WeakHashMap<ByteArray, Int>()
            private var next = 0
            fun of(data: ByteArray): ImagePartId = synchronized(numbers) {
                ImagePartId(numbers.getOrPut(data) { next++ })
            }
        }
    }

    data class BudgetImage(val data: ByteArray, val linuxPath: String?, val mimeType: String)

    data class RequestBudgetPlan(
        val droppedIds: Set<ImagePartId>, val droppedPaths: Map<ImagePartId, String?>,
        val keptBytes: Long, val elidedBytes: Long, val droppedCount: Int, val totalCount: Int,
    ) {
        val mutated: Boolean get() = droppedCount > 0
    }

    fun planRequestBudget(images: List<BudgetImage>, maxBytes: Long = MAX_REQUEST_BYTES): RequestBudgetPlan {
        val selected = ImageBudgetPlanner.select(images.map { minOf(it.data.size.toLong(), MAX_PER_IMAGE_BYTES) }, maxBytes, newestFirst = true)
        val paths = linkedMapOf<ImagePartId, String?>()
        for (index in selected.droppedIndices) {
            val image = images[index]
            paths[ImagePartId.of(image.data)] = image.linuxPath
        }
        val result = RequestBudgetPlan(paths.keys.toSet(), paths, selected.keptBytes, selected.droppedBytes, paths.size, images.size)
        if (result.mutated) AppLogger.info("ImageBudget", "planRequestBudget: in=${images.size} kept=${images.size - result.droppedCount} dropped=${result.droppedCount} keptBytes=${result.keptBytes}B elidedBytes=${result.elidedBytes}B cap=${maxBytes}B")
        return result
    }

    fun elidedImagePlaceholder(linuxPath: String?): String = if (linuxPath == null)
        "[image elided to fit 25MB request budget. Original bytes no longer addressable; ask the user to re-attach if needed.]"
    else "[image elided to fit 25MB request budget. Original at $linuxPath — re-fetch with `read_image $linuxPath` if you need to see it.]"

    fun ensureSpillover(sessionAttachmentsDir: File, data: ByteArray, mimeType: String): String? {
        if (data.isEmpty()) return null
        return try {
            val extension = when (mimeType.lowercase()) {
                "image/png" -> "png"
                "image/jpeg", "image/jpg" -> "jpg"
                "image/webp" -> "webp"
                "image/gif" -> "gif"
                "image/heic" -> "heic"
                else -> "bin"
            }
            val hash = MessageDigest.getInstance("SHA-1").digest(data).joinToString("") { "%02x".format(it) }
            val file = File(sessionAttachmentsDir, "spillover/$hash.$extension")
            file.parentFile?.mkdirs()
            if (!file.exists()) file.writeBytes(data)
            "/var/senko/attachments/spillover/${file.name}"
        } catch (error: Throwable) {
            AppLogger.warning("ImageBudget", "ensureSpillover write failed: ${error.message}")
            null
        }
    }
}
