package com.usesenko.app.images.ui

import androidx.annotation.StringRes
import kotlin.math.roundToLong

/**
 * The curated, photographer-facing names for the Adjust and Effects commands, and the ranges their
 * sliders cover. [ImagesCommandLabelTable] mirrors src/shared/images/ui/command-labels.json, which iOS
 * mirrors too; ImagesChromeTest keeps both equal to the JSON. English text sits beside each resource id.
 * A command that is not in the table (the More list) keeps the engine's label and generated parameter names.
 */
object ImagesCommandLabels {
    data class Param(val label: String, @StringRes val labelRes: Int, val min: Double? = null, val max: Double? = null,
                     val step: Double? = null, val unit: String? = null)
    data class Entry(val title: String, @StringRes val titleRes: Int, val params: Map<String, Param> = emptyMap())

    val commands: Map<String, Entry> get() = ImagesCommandLabelTable.all

    fun isCurated(command: String) = command in commands

    /** The curated title, or null for a command the table does not cover. */
    fun title(command: String): String? = commands[command]?.title
    @StringRes fun titleRes(command: String): Int? = commands[command]?.titleRes

    /**
     * Whether the search text finds a command: the title as displayed ([localized]), the English title,
     * the engine's [label] or its [id], ignoring case.
     */
    fun matches(query: String, id: String, label: String, localized: String? = null): Boolean =
        query.isEmpty() || listOfNotNull(label, id, title(id), localized).any { it.contains(query, ignoreCase = true) }

    /** The curated parameter label, or the generated one ("maxSize" reads "Max Size"). */
    fun label(command: String, param: String): String = commands[command]?.params?.get(param)?.label ?: ImagesParameter.generatedLabel(param)
    @StringRes fun labelRes(command: String, param: String): Int? = commands[command]?.params?.get(param)?.labelRes

    /** The slider range and step for a parameter, only where the table gives one. */
    fun range(command: String, param: String): Pair<ClosedFloatingPointRange<Double>, Double>? {
        val spec = commands[command]?.params?.get(param) ?: return null
        val min = spec.min ?: return null
        val max = spec.max ?: return null
        return if (min < max) (min..max) to (spec.step ?: ((max - min) / 100)) else null
    }

    fun unit(command: String, param: String): String? = commands[command]?.params?.get(param)?.unit
}

sealed interface ImagesParameterControl {
    data class Slider(val range: ClosedFloatingPointRange<Double>, val step: Double, val unit: String) : ImagesParameterControl
    data object Toggle : ImagesParameterControl
    data class Choice(val options: List<String>) : ImagesParameterControl
    data object Number : ImagesParameterControl
    data object Text : ImagesParameterControl
    /** Structured values (curves, arrays, objects) live in a collapsed Advanced section. */
    data object Advanced : ImagesParameterControl
}

private val rangedDefault = Regex("""^-?\d+(\.\d+)?\.\.-?\d+(\.\d+)?=(.+)$""")

/** The engine's default for a ranged number ("0..10=2" is 2); null when the signature has none. */
val ImagesParameter.defaultNumber: Double? get() = rangedDefault.matchEntire(descriptor)?.groupValues?.get(3)?.trim()?.toDoubleOrNull()

/** A boolean's engine default ("bool=true"); false when the signature gives none. */
val ImagesParameter.defaultBool: Boolean get() = boolean && descriptor.endsWith("=true")

/** The control a parameter gets: a slider only where the curated table gives it a range. */
fun ImagesParameter.control(command: String): ImagesParameterControl = when {
    structured -> ImagesParameterControl.Advanced
    boolean -> ImagesParameterControl.Toggle
    options.isNotEmpty() -> ImagesParameterControl.Choice(options)
    numeric -> ImagesCommandLabels.range(command, key)?.let { (range, step) ->
        ImagesParameterControl.Slider(range, step, ImagesCommandLabels.unit(command, key).orEmpty())
    } ?: ImagesParameterControl.Number
    else -> ImagesParameterControl.Text
}

/** The slider's start: the stored value, else the engine default, clamped into the range. */
fun ImagesParameter.sliderStart(stored: String?, range: ClosedFloatingPointRange<Double>): Double =
    (stored?.trim()?.toDoubleOrNull() ?: defaultNumber ?: 0.0).coerceIn(range)

/** A slider value snapped to its step from the range start, as the text the parameter parser reads ("12", "0.25"). */
fun sliderText(value: Double, range: ClosedFloatingPointRange<Double>, step: Double): String {
    val snapped = (range.start + ((value - range.start) / step).roundToLong() * step).coerceIn(range)
    val rounded = (snapped * 10_000).roundToLong() / 10_000.0
    return if (rounded == rounded.toLong().toDouble()) rounded.toLong().toString() else rounded.toString()
}

fun sliderValueText(value: Double, unit: String): String {
    val text = if (value == value.toLong().toDouble()) value.toLong().toString() else ((value * 10_000).roundToLong() / 10_000.0).toString()
    return when (unit) { "" -> text; "px" -> "$text px"; else -> text + unit }
}
