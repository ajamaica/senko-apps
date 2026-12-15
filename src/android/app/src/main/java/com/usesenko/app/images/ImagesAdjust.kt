package com.usesenko.app.images

import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.sign

// Adjust's inline dials and looks: pure rules (no engine, no UI). Pending values are sent to the staged preview as
// `ImagesAdjustRules.steps` and committed as one "Adjust" History step by ImagesModel (its Adjust section).
// iOS twin: ImagesAdjust.swift (the same rules; ImagesAdjustTest ports ImagesAdjustTests).

/** One dial: one parameter of one existing command (spec §4's table, in this order). [id] is the test-tag and iOS name. */
enum class ImagesAdjustDial(val id: String, private val min: Double, private val max: Double) {
    EXPOSURE("exposure", -3.0, 3.0),
    BRIGHTNESS("brightness", -150.0, 150.0),
    CONTRAST("contrast", -50.0, 100.0),
    SATURATION("saturation", -100.0, 100.0),
    VIBRANCE("vibrance", -100.0, 100.0),
    SHARPEN("sharpen", 0.0, 200.0);

    /** Exposure and Sharpen are narrower than their commands' (±20, unbounded amount); the rest are the commands' own. */
    val range: ClosedFloatingPointRange<Double> get() = min..max
    /** What one notch moves (values are rounded to it). */
    val step: Double get() = if (this == EXPOSURE) 0.05 else 1.0
    /** A centre mark at the neutral 0 (Sharpen starts at 0, its left end). */
    val twoSided: Boolean get() = this != SHARPEN
    /** Notches per unit, so rounding works in whole numbers (`step` is 1 / this). */
    internal val perUnit: Double get() = if (this == EXPOSURE) 20.0 else 1.0
}

/** One look: a fixed recipe of existing commands. One at a time; [NONE] clears it. */
enum class ImagesAdjustLook(val id: String) { NONE("none"), WARM("warm"), COOL("cool"), MONO("mono") }

/** Rounds half away from zero, as Swift's `rounded()` (Kotlin's `round` is half-even, `Math.round` half-up). */
internal fun roundAway(value: Double): Double = sign(value) * floor(abs(value) + 0.5)

/** The pending dial values and look. Neutral is 0 for every dial and [ImagesAdjustLook.NONE] for the look. */
data class ImagesAdjustValues(private val dials: Map<ImagesAdjustDial, Double> = emptyMap(), val look: ImagesAdjustLook = ImagesAdjustLook.NONE) {
    operator fun get(dial: ImagesAdjustDial): Double = dials[dial] ?: 0.0
    /** [dial] at [value], clamped to its range and rounded to its step (never a negative zero: a value rounding to 0 is neutral). */
    fun with(dial: ImagesAdjustDial, value: Double): ImagesAdjustValues {
        if (!value.isFinite()) return this
        val clamped = value.coerceIn(dial.range)
        val rounded = roundAway(clamped * dial.perUnit) / dial.perUnit + 0.0
        return copy(dials = if (rounded == 0.0) dials - dial else dials + (dial to rounded))
    }
    val isNeutral: Boolean get() = look == ImagesAdjustLook.NONE && dials.isEmpty()
}

/** Why the dials and looks are off for the selection (the panel's line says to select a photo or pixel layer). */
enum class ImagesAdjustBlock {
    /** No layer is selected. */
    NO_LAYER,
    /** Text, shape, group, adjustment, fill or Smart Object: the commands fail on them. */
    NOT_PIXELS,
    /** Lock All or Lock Pixels. */
    LOCKED,
}

object ImagesAdjustRules {
    /** The History label of the one commit (a key of ImagesHistoryLabelTable). */
    const val HISTORY_LABEL = "Adjust"

    private fun step(id: String, params: JSONObject = JSONObject()) = JSONObject().put("id", id).put("params", params)

    fun lookSteps(look: ImagesAdjustLook): List<JSONObject> = when (look) {
        ImagesAdjustLook.NONE -> emptyList()
        ImagesAdjustLook.WARM -> listOf(step("image.adjustments.photoFilter", JSONObject().put("filter", "warming85").put("density", 25)))
        ImagesAdjustLook.COOL -> listOf(step("image.adjustments.photoFilter", JSONObject().put("filter", "cooling80").put("density", 25)))
        ImagesAdjustLook.MONO -> listOf(step("image.adjustments.blackWhite"))
    }

    /**
     * The look first, then the dials in table order, skipping neutral ones. Brightness and Contrast share one step (both
     * values sent when either is set); Sharpen 0 is no step. No other parameters are sent. Each step is `{id, params}`.
     */
    fun steps(values: ImagesAdjustValues): List<JSONObject> = buildList {
        addAll(lookSteps(values.look))
        val exposure = values[ImagesAdjustDial.EXPOSURE]
        if (exposure != 0.0) add(step("image.adjustments.exposure", JSONObject().put("exposure", exposure)))
        val brightness = values[ImagesAdjustDial.BRIGHTNESS]; val contrast = values[ImagesAdjustDial.CONTRAST]
        if (brightness != 0.0 || contrast != 0.0) {
            add(step("image.adjustments.brightnessContrast", JSONObject().put("brightness", brightness).put("contrast", contrast)))
        }
        val saturation = values[ImagesAdjustDial.SATURATION]
        if (saturation != 0.0) add(step("image.adjustments.hueSaturation", JSONObject().put("saturation", saturation)))
        val vibrance = values[ImagesAdjustDial.VIBRANCE]
        if (vibrance != 0.0) add(step("image.adjustments.vibrance", JSONObject().put("vibrance", vibrance)))
        val sharpen = values[ImagesAdjustDial.SHARPEN]
        if (sharpen != 0.0) add(step("filter.sharpen.unsharpMask", JSONObject().put("amount", sharpen)))
    }

    /** [steps] as the JSON array the staged preview (action 23) and the labelled commit (action 26) take. */
    fun stepsJson(values: ImagesAdjustValues): String = stepsJson(steps(values))
    fun stepsJson(steps: List<JSONObject>): String = JSONArray().apply { steps.forEach { put(it) } }.toString()

    /**
     * Null when the dials can act on the layer (an unlocked pixel layer); otherwise why not. [locks] is the layer's own
     * (`{all, position, pixels, transparency}`; a group's lock is not looked at).
     */
    fun blocked(kind: String?, locks: JSONObject?): ImagesAdjustBlock? = when {
        kind == null -> ImagesAdjustBlock.NO_LAYER
        kind != "Pixel" -> ImagesAdjustBlock.NOT_PIXELS
        locks?.optBoolean("all") == true || locks?.optBoolean("pixels") == true -> ImagesAdjustBlock.LOCKED
        else -> null
    }

    fun eligible(kind: String?, locks: JSONObject?): Boolean = blocked(kind, locks) == null
}

/**
 * Adjust's pending state: the values, the dial the phone's big slider drives, the layer the values belong to, and the rules
 * for Undo, Redo and the commit. Immutable (it lives in [ImagesState], updated atomically): [take] hands the steps over
 * exactly once; [restore] puts them back after a failed commit.
 */
data class ImagesAdjustSession(
    val values: ImagesAdjustValues = ImagesAdjustValues(),
    val active: ImagesAdjustDial = ImagesAdjustDial.EXPOSURE,
    /** The layer the pending values belong to (set with the first value; another layer's values are never kept). */
    val layer: Long? = null,
) {
    val isPending: Boolean get() = !values.isNeutral

    fun set(dial: ImagesAdjustDial, value: Double) = copy(values = values.with(dial, value))
    fun setLook(look: ImagesAdjustLook) = copy(values = values.copy(look = look))
    /** Back to neutral (the active dial stays). */
    fun reset() = copy(values = ImagesAdjustValues())
    /** Undo with values pending acts as Reset and leaves History alone (the reset session). Null: nothing pending, the engine undoes. */
    fun undo(): ImagesAdjustSession? = if (isPending) reset() else null
    /** Redo waits until nothing is pending. */
    fun redoEnabled(canRedo: Boolean) = canRedo && !isPending
    /** The steps to commit and the session back to neutral; null when nothing is pending. */
    fun take(): Pair<List<JSONObject>, ImagesAdjustSession>? = if (!isPending) null else ImagesAdjustRules.steps(values) to reset()
    /** A failed commit's values come back, unless new ones were set meanwhile (those win). */
    fun restore(values: ImagesAdjustValues): ImagesAdjustSession = if (isPending) this else copy(values = values)
    /** The session for [layer]: unchanged when the values are its own (or none are pending); another layer's are dropped. */
    fun forLayer(layer: Long?): ImagesAdjustSession = when {
        this.layer == layer -> this
        !isPending -> copy(layer = layer)
        else -> reset().copy(layer = layer)
    }
}

/** The active layer's id in [ImagesState.document], or null with none. */
internal fun ImagesState.activeLayerId(): Long? = document?.takeIf { it.has("activeLayer") && !it.isNull("activeLayer") }?.optLong("activeLayer")

/** Why Adjust's dials are off for the active layer (null: an unlocked pixel layer, they work). */
val ImagesState.adjustBlocked: ImagesAdjustBlock?
    get() = activeLayer().let { layer -> ImagesAdjustRules.blocked(layer?.optString("kind")?.takeIf { it.isNotEmpty() }, layer?.optJSONObject("locks")) }
val ImagesState.adjustEligible: Boolean get() = adjustBlocked == null
/** Undo (buttons, menu, keys): the engine has a step, or Adjust's pending values are there to clear. */
val ImagesState.canUndoNow: Boolean get() = undo > 0 || adjust.isPending
/** Redo (buttons, menu, keys): the engine has a step to redo and no Adjust values are pending. */
val ImagesState.canRedoNow: Boolean get() = adjust.redoEnabled(redo > 0)
