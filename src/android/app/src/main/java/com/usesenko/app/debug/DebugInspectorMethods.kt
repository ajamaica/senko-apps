package com.usesenko.app.debug

import android.app.Activity
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.SemanticsPropertyKey
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.lang.ref.WeakReference

/** A main-thread snapshot index shared by tree, search, inspect and highlight. */
object DebugInspectorMethods {
    private val snapshot = mutableMapOf<String, WeakReference<Any>>()
    private fun address(value: Any) = "0x" + Integer.toHexString(System.identityHashCode(value))
    private fun remember(value: Any) { snapshot[address(value)] = WeakReference(value) }
    private fun <T> property(node: SemanticsNode, key: SemanticsPropertyKey<T>): T? =
        runCatching { node.config[key] }.getOrNull()

    private fun rectangle(left: Int, top: Int, width: Int, height: Int): JSONObject = JSONObject()
        .put("left", left).put("top", top).put("right", left + width).put("bottom", top + height)
        .put("width", width).put("height", height)

    private fun bounds(value: Any): JSONObject = when (value) {
        is View -> {
            val location = IntArray(2)
            value.getLocationOnScreen(location)
            rectangle(location[0], location[1], value.width, value.height)
        }
        is SemanticsNode -> value.boundsInWindow.let {
            rectangle(it.left.toInt(), it.top.toInt(), it.width.toInt(), it.height.toInt())
        }
        else -> JSONObject()
    }

    private fun description(value: Any, detailed: Boolean = false): JSONObject {
        val result = JSONObject().put("address", address(value)).put("bounds", bounds(value))
        when (value) {
            is View -> {
                result.put("type", value.javaClass.simpleName)
                (value as? TextView)?.text?.toString()?.takeIf { it.isNotEmpty() }?.let { result.put("text", it) }
                value.contentDescription?.toString()?.takeIf { it.isNotEmpty() }?.let { result.put("description", it) }
                if (detailed) result.put("visible", value.visibility == View.VISIBLE).put("enabled", value.isEnabled)
            }
            is SemanticsNode -> {
                result.put("type", "SemanticsNode")
                val text = property(value, SemanticsProperties.Text)?.joinToString(" ") { it.text }
                text?.takeIf { it.isNotEmpty() }?.let { result.put("text", it) }
                property(value, SemanticsProperties.ContentDescription)?.joinToString(" ")?.takeIf { it.isNotEmpty() }
                    ?.let { result.put("description", it) }
                property(value, SemanticsProperties.TestTag)?.let { result.put("testTag", it) }
                property(value, SemanticsProperties.Role)?.let { result.put("role", it.toString()) }
            }
        }
        return result
    }

    private fun semantics(view: View): SemanticsNode? = runCatching {
        val getter = view.javaClass.methods.firstOrNull { it.name == "getSemanticsOwner" && it.parameterCount == 0 }
            ?: return@runCatching null
        val owner = getter.invoke(view) ?: return@runCatching null
        owner.javaClass.getMethod("getUnmergedRootSemanticsNode").invoke(owner) as? SemanticsNode
    }.getOrNull()

    private fun children(value: Any): List<Any> = when (value) {
        is ViewGroup -> (0 until value.childCount).map { value.getChildAt(it) }
        is SemanticsNode -> value.children
        else -> emptyList()
    }

    suspend fun viewTree(activity: Activity, maxDepth: Int): JSONArray = withContext(Dispatchers.Main) {
        snapshot.clear()
        fun render(value: Any, depth: Int): JSONObject {
            remember(value)
            return description(value).apply {
                if (depth < maxDepth) {
                    val descendants = children(value)
                    if (descendants.isNotEmpty()) put("children", JSONArray().apply { descendants.forEach { put(render(it, depth + 1)) } })
                    if (value is View) semantics(value)?.let { put("compose", JSONArray().put(render(it, depth + 1))) }
                }
            }
        }
        JSONArray().put(render(activity.window.decorView, 0))
    }

    suspend fun search(activity: Activity, keyword: String, scope: String): JSONArray = withContext(Dispatchers.Main) {
        snapshot.clear()
        val results = JSONArray()
        fun visit(value: Any) {
            val node = description(value, true)
            val typeFields = if (value is SemanticsNode) listOf("role", "testTag") else listOf("type")
            val textFields = listOf("text", "description")
            val fields = when (scope) {
                "type" -> typeFields
                "text" -> textFields
                else -> typeFields + textFields
            }
            if (fields.any { node.optString(it, "").contains(keyword, ignoreCase = true) }) {
                remember(value)
                results.put(node)
            }
            children(value).forEach { visit(it) }
            if (value is View) semantics(value)?.let { visit(it) }
        }
        visit(activity.window.decorView)
        results
    }

    suspend fun inspect(activity: Activity, address: String): JSONObject? = withContext(Dispatchers.Main) {
        val value = snapshot[address]?.get() ?: return@withContext null
        description(value, true).apply {
            when (value) {
                is View -> {
                    put("class", value.javaClass.name).put("alpha", value.alpha.toDouble())
                    if (value.id != View.NO_ID) {
                        put("idHex", "0x%08x".format(value.id))
                        runCatching { value.resources.getResourceEntryName(value.id) }.getOrNull()?.let { put("idName", it) }
                    }
                }
                is SemanticsNode -> {
                    val actions = JSONArray()
                    listOf(SemanticsActions.OnClick to "onClick", SemanticsActions.OnLongClick to "onLongClick",
                        SemanticsActions.SetText to "setText", SemanticsActions.ScrollBy to "scrollBy").forEach { (key, name) ->
                        if (value.config.contains(key)) actions.put(name)
                    }
                    if (actions.length() > 0) put("actions", actions)
                    property(value, SemanticsProperties.EditableText)?.let { put("editableText", it.text) }
                    property(value, SemanticsProperties.StateDescription)?.let { put("state", it) }
                }
            }
        }
    }

    suspend fun highlight(activity: Activity, address: String, color: String, durationSec: Double): Boolean = withContext(Dispatchers.Main) {
        val value = snapshot[address]?.get() ?: return@withContext false
        val host = activity.window.decorView as? ViewGroup ?: return@withContext false
        val rect = bounds(value)
        val tint = when (color.lowercase()) {
            "red" -> Color.RED
            "green" -> Color.GREEN
            "blue" -> Color.BLUE
            "yellow" -> Color.YELLOW
            "purple" -> 0xff800080.toInt()
            "orange" -> 0xffffa500.toInt()
            else -> runCatching { Color.parseColor(color) }.getOrDefault(Color.RED)
        }
        val overlay = View(activity).apply {
            background = GradientDrawable().apply { setColor(Color.TRANSPARENT); setStroke(3, tint) }
        }
        val origin = IntArray(2)
        host.getLocationOnScreen(origin)
        val params = FrameLayout.LayoutParams(rect.optInt("width"), rect.optInt("height")).apply {
            gravity = Gravity.TOP or Gravity.LEFT
            leftMargin = rect.optInt("left") - origin[0]
            topMargin = rect.optInt("top") - origin[1]
        }
        host.addView(overlay, params)
        Handler(Looper.getMainLooper()).postDelayed({ host.removeView(overlay) }, (durationSec.coerceIn(0.1, 10.0) * 1000).toLong())
        true
    }
}
