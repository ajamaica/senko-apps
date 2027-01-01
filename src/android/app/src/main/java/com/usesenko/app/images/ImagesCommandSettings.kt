package com.usesenko.app.images

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.images.ui.ImagesCommandLabels
import com.usesenko.app.images.ui.ImagesParameter
import org.json.JSONObject

/**
 * One command's settings while they are open (Effects, More, All adjustments, a layer's own adjustment): what is typed, and
 * its live preview on the canvas. The model holds them ([ImagesModel.commandSettings]) from the moment the command opens
 * until it closes, not a view: a fold or a rotation moves the form between the panel and the inspector, and the inspector's
 * History tab hides it, without losing a value or the preview. Main thread. iOS twin: ImagesCommandSettings.swift.
 *
 * [command] is the registry's. With [layer] (an adjustment layer) the settings are that layer's own, and Apply changes it.
 */
@Stable
class ImagesCommandSettings internal constructor(private val model: ImagesModel, val command: JSONObject, layer: JSONObject?) {
    /** The command Apply runs. */
    val id: String = if (layer == null) command.getString("id") else "layer.setAdjustment"
    private val targetLayer: Long? = layer?.getLong("id")
    val fields = ImagesParameter.fields(command.getString("params"))
    /** "curves" or "levels" when the command has those controls instead of a row per parameter. */
    val tone: String? = (layer?.optString("adjustmentKind") ?: id.substringAfterLast('.')).takeIf { it == "curves" || it == "levels" }
    val enabled: Boolean = layer != null || command.getBoolean("enabled")
    val previewable: Boolean = enabled && ImagesModel.previewable(id)

    /** The parameters as text, by name. One that isn't here keeps the engine's default. */
    private val values = mutableStateMapOf<String, String>()
    /** Curves' and Levels' parameters, and the channel and curve point being edited. */
    private val toneValues = mutableStateMapOf<String, Any>()
    var toneChannel by mutableStateOf("")
    var tonePoint by mutableIntStateOf(0)
    var showsAdvanced by mutableStateOf(false)
    private val openedValues: Map<String, String>
    private val openedTone: Map<String, String>

    /** They hold a value they didn't open with, which closing them would lose. */
    var changed by mutableStateOf(false)
        private set
    /** The live preview on the canvas (a staged render; no history until Apply). */
    var preview by mutableStateOf(ImagesModel.previewsByDefault(id, model.state.value.snapshot?.bitmap?.let { it.width * it.height } ?: Int.MAX_VALUE))
        private set
    /** Why Apply couldn't read the settings, or what the engine said. */
    var validation by mutableStateOf<String?>(null)
        private set
    /** Apply is running the command: Cancel waits for it. */
    var applying by mutableStateOf(false)
        private set
    /** How many times Apply was refused, so the form brings its message into view each time. */
    var refusals by mutableIntStateOf(0)
        private set
    /** The image the settings are for; null until what was pending when they opened has landed. */
    private var identity by mutableStateOf<ImageIdentity?>(null)

    init {
        layer?.optJSONObject("adjustmentParams")?.let { saved ->
            saved.keys().forEach { key -> values[key] = saved.get(key).toString(); toneValues[key] = saved.get(key) }
        }
        openedValues = filled()
        openedTone = toneValues.mapValues { it.value.toString() }
    }

    operator fun get(key: String): String? = values[key]
    operator fun set(key: String, value: String) { values[key] = value; valuesChanged() }
    fun tone(): Map<String, Any> = toneValues
    /** Null is the parameter's default. */
    fun setTone(key: String, value: Any?) { if (value == null) toneValues.remove(key) else toneValues[key] = value; valuesChanged() }
    fun showPreview(on: Boolean) { preview = on; updatePreview() }

    /** The image changed under the open settings (not by their own Apply): they can't be applied any more. */
    fun isStale(now: ImageIdentity?): Boolean = !applying && identity != null && identity != now
    fun canApply(state: ImagesState): Boolean = !state.busy && enabled && identity != null && !isStale(state.identity)

    /** The command's parameters as the form has them now (Apply and the preview send the same); a value it can't read throws the message to show. */
    private fun parameters(): JSONObject {
        val strings = com.usesenko.app.i18n.LocaleWrap.localized(model.application)
        return ImagesParameter.parameters(fields, values) { res, field ->
            strings.getString(res, ImagesCommandLabels.labelRes(id, field.key)?.let { strings.getString(it) } ?: field.label)
        }.apply {
            if (tone != null) toneValues.forEach { (key, value) -> put(key, value) }
            targetLayer?.let { put("layer", it) }
        }
    }

    /** The image is ready: the settings are for [now], and the preview starts. */
    internal fun opened(now: ImageIdentity?) { identity = now; updatePreview() }

    /** Runs the command; [ran] when it did without an error. Otherwise the form says what is wrong. */
    internal fun apply(ran: () -> Unit) {
        if (!canApply(model.state.value)) return
        val params = runCatching { parameters() }.getOrElse { refused(it.message); return }
        validation = null
        applying = true
        model.runSettings(id, params, identity) { error ->
            applying = false
            if (error == null) ran() else refused(error)
        }
    }
    private fun refused(message: String?) { validation = message; refusals++ }

    /** Without the emptied fields, which are their defaults again. */
    private fun filled() = values.filterValues { it.isNotBlank() }
    private fun valuesChanged() {
        changed = filled() != openedValues || toneValues.mapValues { it.value.toString() } != openedTone
        updatePreview()
    }

    /** Preview off, a value that can't be read or an image that changed: the canvas shows the image as it is. */
    private fun updatePreview() {
        if (identity == null) return
        val params = if (!preview || !previewable || applying || isStale(model.state.value.identity)) null else runCatching { parameters() }.getOrNull()
        model.previewSettings(this, params)
    }
}
