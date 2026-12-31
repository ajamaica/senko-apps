package com.usesenko.app.images

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Crop's open frame (a draft: no history until ✓). [rect] is in document pixels, unrotated; [angle] degrees clockwise turn it
 * about its own centre. [aspect] is the fixed width ÷ height (null: free) and [aspectKey] the menu pick behind it. [base] is
 * the frame the user last set (a drag, an aspect pick, a reset): Straighten fits every angle from it, so going back toward
 * 0° gives the size back. iOS twin: ImagesCropDraft.
 */
data class ImagesCropDraft(
    val rect: ImagesRect, val aspect: Double? = null, val angle: Double = 0.0, val aspectKey: String = "free", val base: ImagesRect = rect,
)

/** What `image.crop` is sent: whole pixels, the angle in degrees. */
data class ImagesCropFrame(val x: Int, val y: Int, val width: Int, val height: Int, val angle: Double)

/** Crop's rules (pure; iOS twin: the Crop extension of ImagesEditorModel). The frame constraints come from [ImagesCanvasGeometry.crop]. */
object ImagesCrop {
    const val MAX_ANGLE = 45.0
    /**
     * A straightened frame stays this many pixels inside the canvas edge. The engine turns the canvas upright and resamples
     * it, so a corner exactly on the edge lands on a half-covered pixel (alpha < 255 on a layer without a Background fill).
     */
    const val MARGIN = 1.0
    data class Aspect(val key: String, val ratio: Double?)
    /** The aspect menu, in order; `original` is the canvas's own ratio. Ids: `images.crop.aspect.<key>`. */
    val aspects = listOf(Aspect("free", null), Aspect("original", null), Aspect("1x1", 1.0), Aspect("4x3", 4.0 / 3), Aspect("3x2", 3.0 / 2), Aspect("16x9", 16.0 / 9),
        Aspect("3x4", 3.0 / 4), Aspect("2x3", 2.0 / 3), Aspect("9x16", 9.0 / 16))

    /** The width ÷ height [key] fixes on a canvas: null for Free (and an unknown key), the canvas's own for Original. */
    fun ratio(key: String, width: Int, height: Int): Double? =
        if (key == "original") width.toDouble() / max(height, 1) else aspects.firstOrNull { it.key == key }?.ratio

    /**
     * The frame on the whole canvas at 0°, free aspect (opening the tool, ✕, a revision from elsewhere). After ✓ the pick is
     * kept ([key]), so the next crop of a set stays on the ratio. The frame is the whole canvas even when rounding left it a
     * pixel off the ratio: nothing to apply until a handle moves.
     */
    fun fresh(width: Int, height: Int, key: String = "free"): ImagesCropDraft {
        val ratio = ratio(key, width, height)
        return ImagesCropDraft(ImagesRect(0.0, 0.0, width.toDouble(), height.toDouble()), aspect = ratio, aspectKey = if (ratio == null) "free" else key)
    }

    /** The frame differs from the whole canvas at 0°: there is something to apply (or cancel). */
    fun dirty(draft: ImagesCropDraft, width: Int, height: Int): Boolean = draft.angle != 0.0 || abs(draft.rect.x) > 0.5 || abs(draft.rect.y) > 0.5 ||
        abs(draft.rect.w - width) > 0.5 || abs(draft.rect.h - height) > 0.5

    /** ✓ is enabled when the frame is not empty and is not the untouched canvas. */
    fun canApply(draft: ImagesCropDraft, width: Int, height: Int): Boolean = dirty(draft, width, height) && draft.rect.w >= 1 && draft.rect.h >= 1

    /** A handle drag or move produced [rect]: kept inside the (rotated) canvas and on the aspect. [slide]: it was a move (keeps its size). */
    fun setRect(draft: ImagesCropDraft, rect: ImagesRect, width: Int, height: Int, slide: Boolean): ImagesCropDraft {
        val fitted = ImagesCanvasGeometry.crop(rect, width.toDouble(), height.toDouble(), draft.aspect, draft.angle, slide)
        return draft.copy(rect = fitted, base = fitted)
    }

    /** Straighten: every angle fits from [ImagesCropDraft.base], not from the already shrunk frame. */
    fun setAngle(draft: ImagesCropDraft, angle: Double, width: Int, height: Int): ImagesCropDraft {
        val turned = angle.coerceIn(-MAX_ANGLE, MAX_ANGLE)
        val fitted = ImagesCanvasGeometry.crop(draft.base, width.toDouble(), height.toDouble(), draft.aspect, turned, slide = true)
        return draft.copy(angle = turned, rect = fitted)
    }

    /** An aspect preset by key (`original` is the canvas's ratio; an unknown key is free). */
    fun setAspect(draft: ImagesCropDraft, key: String, width: Int, height: Int): ImagesCropDraft {
        val ratio = ratio(key, width, height)
        val fitted = ImagesCanvasGeometry.crop(draft.rect, width.toDouble(), height.toDouble(), ratio, draft.angle)
        return draft.copy(aspect = ratio, aspectKey = if (aspects.any { it.key == key }) key else "free", rect = fitted, base = fitted)
    }

    /**
     * The `image.crop` frame for [draft] on a [width]×[height] canvas, or null with nothing to apply. Both edges are rounded
     * and the size derived, so x + width never passes the canvas. At 0° the result is clamped to the canvas. A straightened
     * frame turns about its centre, so after rounding the centre is placed again so no rotated corner lands outside, or on the
     * edge ([MARGIN]): either would leave a transparent band. Rounding can grow the size by a pixel; the size shrinks until a whole-
     * pixel position exists.
     */
    fun frame(draft: ImagesCropDraft, width: Int, height: Int): ImagesCropFrame? {
        if (!canApply(draft, width, height)) return null
        val r = draft.rect
        fun round(v: Double) = floor(v + 0.5).toInt()
        val x0 = round(r.x); val x1 = round(r.maxX); val y0 = round(r.y); val y1 = round(r.maxY)
        var w = max(1, x1 - x0); var h = max(1, y1 - y0)
        if (draft.angle == 0.0) {
            val x = min(max(x0, 0), width - 1); val y = min(max(y0, 0), height - 1)
            return ImagesCropFrame(x, y, min(max(x1, x + 1), width) - x, min(max(y1, y + 1), height) - y, 0.0)
        }
        val radians = Math.toRadians(draft.angle)
        val k = abs(cos(radians)); val s = abs(sin(radians))
        val eps = 1e-6
        while (true) {
            val hx = (w * k + h * s) / 2; val hy = (w * s + h * k) / 2
            // The centre (x + w/2) must keep the rotated half-extents, plus [MARGIN], inside the canvas: x in [hx + m - w/2, width - hx - m - w/2].
            val xLo = ceil(hx + MARGIN - w / 2.0 - eps); val xHi = floor(width - hx - MARGIN - w / 2.0 + eps)
            val yLo = ceil(hy + MARGIN - h / 2.0 - eps); val yHi = floor(height - hy - MARGIN - h / 2.0 + eps)
            if (xLo <= xHi && yLo <= yHi) {
                val x = min(max(x0.toDouble(), xLo), xHi).roundToInt(); val y = min(max(y0.toDouble(), yLo), yHi).roundToInt()
                return ImagesCropFrame(x, y, w, h, draft.angle)
            }
            if (w == 1 && h == 1) return ImagesCropFrame(min(max(x0, 0), width - 1), min(max(y0, 0), height - 1), 1, 1, draft.angle)
            // Shrink along the frame's ratio (the aspect when fixed), so 16:9 and 3:2 do not drift a pixel at a time.
            val ratio = draft.aspect ?: (w.toDouble() / h)
            if (w >= h * ratio) { w = max(1, w - 1); h = max(1, (w / ratio).roundToInt()) } else { h = max(1, h - 1); w = max(1, (h * ratio).roundToInt()) }
        }
    }
}

/** The canvas the crop frames: the snapshot's size. */
internal fun ImagesState.cropCanvas(): Pair<Int, Int>? = snapshot?.bitmap?.let { it.width to it.height }

/** Crop is open and its frame differs from the untouched canvas (Undo, tool switches and revisions drop it). */
fun ImagesState.cropDirty(): Boolean {
    val draft = crop ?: return false
    val (w, h) = cropCanvas() ?: return false
    return inspector == ImagesTools.Inspector.CROP && ImagesCrop.dirty(draft, w, h)
}

/** ✓ is enabled: not busy, and there is a frame to apply. */
fun ImagesState.cropCanApply(): Boolean {
    val draft = crop ?: return false
    val (w, h) = cropCanvas() ?: return false
    return !busy && inspector == ImagesTools.Inspector.CROP && ImagesCrop.canApply(draft, w, h)
}
