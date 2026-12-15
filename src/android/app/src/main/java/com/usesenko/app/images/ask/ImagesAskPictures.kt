package com.usesenko.app.images.ask

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.model.LLMMediaAttachment
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.decks.ask.ManagedSlidesImageGenerator
import com.usesenko.app.decks.ask.SlidesImageUnavailable
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.provider.ProviderFactory
import com.usesenko.app.provider.openai.OpenAIProvider
import java.io.ByteArrayOutputStream
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Where `senko_picture` gets its pictures (plan 2026-10-19 P4 Task 6): the managed `senko-image` model, or a fake in tests.
 * [generate] makes a new picture (`/images/generations`); [edit] makes one from a reference (`/images/edits`, which has no
 * mask: the device masks the result). iOS twin: Images/Ask/ImagesAskPictures.swift.
 */
interface ImagesPictureGenerator {
    /** PNG, JPEG or WebP bytes showing [prompt]. Cancelling the caller cancels the request. */
    suspend fun generate(prompt: String, size: String, quality: String): ByteArray
    /** PNG, JPEG or WebP bytes: [reference] (a PNG at [size]) changed as [prompt] asks. */
    suspend fun edit(prompt: String, reference: ByteArray, size: String, quality: String): ByteArray
}

/**
 * The managed `senko-image` path, as [ManagedSlidesImageGenerator]: the Senko account's image entry (the same pick),
 * [ProviderFactory.create] for the `senko-managed` instance and [OpenAIProvider.generateImage] / [OpenAIProvider.editImage],
 * which go through SenkoApiClient.mediaRequest with its account and billing rules. One request per call: nothing here
 * retries, so a picture is never asked for (or billed) twice. No consent gate on Android, as Slides. Without a Senko account
 * image model, or in a build without Senko access, it throws [SlidesImageUnavailable].
 */
class ManagedImagesPictureGenerator(
    private val entry: suspend () -> Pair<ProviderInstance, ModelEntry>?,
    /** The managed provider, built only when the build has Senko access (null: unavailable). */
    private val provider: suspend (ProviderInstance, LLMModel) -> LLMProvider?,
    private val emptyMessage: String = ManagedSlidesImageGenerator.EMPTY,
) : ImagesPictureGenerator {
    constructor(app: SenkoApp, emptyMessage: String = ManagedSlidesImageGenerator.EMPTY) : this(
        { ManagedSlidesImageGenerator.managedEntry(app) },
        { instance, model -> if (SenkoApiClient.get(app).configured) ProviderFactory.create(instance, "", model, app) else null },
        emptyMessage,
    )

    override suspend fun generate(prompt: String, size: String, quality: String): ByteArray =
        picture(openAI().generateImage(prompt, 1, size, quality))

    override suspend fun edit(prompt: String, reference: ByteArray, size: String, quality: String): ByteArray =
        picture(openAI().editImage(prompt, listOf(LLMMessage.ImagePart(reference, "image/png")), 1, size, quality))

    private suspend fun openAI(): OpenAIProvider {
        val (instance, model) = entry() ?: throw SlidesImageUnavailable()
        return provider(instance, model.model) as? OpenAIProvider ?: throw SlidesImageUnavailable()
    }

    private fun picture(response: LLMResponse): ByteArray =
        response.mediaAttachments.firstOrNull { it.type == LLMMediaAttachment.MediaType.IMAGE }?.data?.takeIf { it.isNotEmpty() }
            ?: throw IllegalStateException(emptyMessage)
}

/** The pixel work of a selection fill (spec §4.6: no server mask). [BitmapImagesFillRaster] in the app; a fake on the JVM. */
interface ImagesFillRaster {
    /**
     * The reference for [plan]: the canvas crop `plan.rect` with `plan.pad` transparent pixels around it, scaled to
     * `plan.size` (at most 1536 on its long side), as PNG. [composite] is the image's PNG at canvas size.
     */
    fun reference(composite: ByteArray, plan: ImagesAsk.FillPlan): ByteArray
    /** The part of [picture] (made from a reference padded by `plan.pad`) that covers `plan.rect`, as PNG; never stretched. */
    fun unpad(picture: ByteArray, plan: ImagesAsk.FillPlan): ByteArray
}

/** The pure parts of the fill's raster work (shared by [BitmapImagesFillRaster] and the JVM fake). */
object ImagesAskRaster {
    /** The largest reference the managed edit takes (8 MB). */
    const val REFERENCE_BYTES = 8 * 1024 * 1024
    /** A picture or composite that couldn't be decoded or drawn (said to the model, in imageFailed). */
    const val UNREADABLE = "the picture couldn't be read" // l10n-ok: said to the model

    /** `"1536x1024"` → (1536, 1024); null for anything else. */
    fun dimensions(size: String): Pair<Int, Int>? {
        val parts = size.split("x").mapNotNull { it.toIntOrNull() }
        if (parts.size != 2 || parts[0] <= 0 || parts[1] <= 0) return null
        return parts[0] to parts[1]
    }

    /** The file extension the engine's import reads [bytes] as: jpg, webp or png. */
    fun fileExtension(bytes: ByteArray): String = when {
        bytes.size >= 3 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte() && bytes[2] == 0xFF.toByte() -> "jpg"
        bytes.size >= 12 && String(bytes, 8, 4, Charsets.US_ASCII) == "WEBP" -> "webp"
        else -> "png"
    }

    /** A PNG's width and height from its IHDR; null for anything else. */
    fun pngSize(bytes: ByteArray): Pair<Int, Int>? {
        if (bytes.size < 24 || bytes[0] != 0x89.toByte() || String(bytes, 12, 4, Charsets.US_ASCII) != "IHDR") return null
        fun int(at: Int) = ((bytes[at].toInt() and 255) shl 24) or ((bytes[at + 1].toInt() and 255) shl 16) or
            ((bytes[at + 2].toInt() and 255) shl 8) or (bytes[at + 3].toInt() and 255)
        return int(16) to int(20)
    }

    /**
     * The crop `[x, y, width, height]` of a [width]×[height] picture made from a reference padded by `plan.pad` that covers
     * `plan.rect`, at the picture's own resolution (iOS `unpad`'s rect: rounded, at least 1, inside the picture).
     */
    fun unpadRect(width: Int, height: Int, plan: ImagesAsk.FillPlan): IntArray {
        val paddedWidth = (plan.rect[2] + plan.pad[0] + plan.pad[2]).toDouble()
        val paddedHeight = (plan.rect[3] + plan.pad[1] + plan.pad[3]).toDouble()
        val sx = width / paddedWidth
        val sy = height / paddedHeight
        val x = (plan.pad[0] * sx).roundToInt().coerceIn(0, width - 1)
        val y = (plan.pad[1] * sy).roundToInt().coerceIn(0, height - 1)
        val w = max(1, (plan.rect[2] * sx).roundToInt()).coerceAtMost(width - x)
        val h = max(1, (plan.rect[3] * sy).roundToInt()).coerceAtMost(height - y)
        return intArrayOf(x, y, w, h)
    }
}

/** [ImagesFillRaster] with android.graphics: called off the main thread (ImagesEditorHost runs it on Dispatchers.Default). */
object BitmapImagesFillRaster : ImagesFillRaster {
    private fun unreadable(): Nothing = throw IllegalStateException(ImagesAskRaster.UNREADABLE)

    override fun reference(composite: ByteArray, plan: ImagesAsk.FillPlan): ByteArray {
        val (width, height) = ImagesAskRaster.dimensions(plan.size) ?: unreadable()
        val paddedWidth = (plan.rect[2] + plan.pad[0] + plan.pad[2]).toDouble()
        val paddedHeight = (plan.rect[3] + plan.pad[1] + plan.pad[3]).toDouble()
        val sx = width / paddedWidth
        val sy = height / paddedHeight
        // Only the plan's rect is decoded (inside the canvas by fillPlan), subsampled while it stays at least the
        // reference's resolution: a 24-MP composite never lands in memory whole.
        var sample = 1
        while (sx * sample * 2 <= 1.0 && sy * sample * 2 <= 1.0) sample *= 2
        val region = Rect(plan.rect[0], plan.rect[1], plan.rect[0] + plan.rect[2], plan.rect[1] + plan.rect[3])
        @Suppress("DEPRECATION")
        val decoder = (if (android.os.Build.VERSION.SDK_INT >= 31) BitmapRegionDecoder.newInstance(composite, 0, composite.size)
            else BitmapRegionDecoder.newInstance(composite, 0, composite.size, false)) ?: unreadable()
        val crop = try {
            decoder.decodeRegion(region, BitmapFactory.Options().apply { inSampleSize = sample; inPreferredConfig = Bitmap.Config.ARGB_8888 })
        } finally { decoder.recycle() } ?: unreadable()
        val out = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        try {
            // The crop's top-left lands after the left and top padding; the rest of the reference stays transparent.
            val matrix = Matrix().apply {
                postScale((plan.rect[2] * sx / crop.width).toFloat(), (plan.rect[3] * sy / crop.height).toFloat())
                postTranslate((plan.pad[0] * sx).toFloat(), (plan.pad[1] * sy).toFloat())
            }
            Canvas(out).drawBitmap(crop, matrix, Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG))
            // At most 1536×1024 RGBA: always well under the service's 8 MB as PNG (which keeps the transparent pad).
            return png(out)
        } finally { crop.recycle(); out.recycle() }
    }

    override fun unpad(picture: ByteArray, plan: ImagesAsk.FillPlan): ByteArray {
        val image = BitmapFactory.decodeByteArray(picture, 0, picture.size) ?: unreadable()
        try {
            if (plan.pad.all { it == 0 }) return png(image)
            val (x, y, w, h) = ImagesAskRaster.unpadRect(image.width, image.height, plan).toList()
            val cut = Bitmap.createBitmap(image, x, y, w, h)
            try { return png(cut) } finally { if (cut !== image) cut.recycle() }
        } finally { image.recycle() }
    }

    private fun png(bitmap: Bitmap): ByteArray {
        val out = ByteArrayOutputStream()
        if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)) unreadable()
        return out.toByteArray()
    }
}

/**
 * DEBUG only (ImagesActivity's `imagesAskFake` extra): a solid ember picture of the requested size, never a request. UI
 * tests and screenshots see Senko's picture land without a model call. iOS twin: ScriptedImagesPictureGenerator.uiTest.
 */
object DebugImagesPictureGenerator : ImagesPictureGenerator {
    override suspend fun generate(prompt: String, size: String, quality: String): ByteArray = picture(size)

    override suspend fun edit(prompt: String, reference: ByteArray, size: String, quality: String): ByteArray = picture(size)

    private fun picture(size: String): ByteArray {
        val (width, height) = ImagesAskRaster.dimensions(size) ?: (1024 to 1024)
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        try {
            bitmap.eraseColor(0xFFAF451F.toInt())
            return ByteArrayOutputStream().use { out -> bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); out.toByteArray() }
        } finally {
            bitmap.recycle()
        }
    }
}
