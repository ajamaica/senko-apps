package com.usesenko.app.provider

import java.io.File
import org.json.JSONArray
import org.json.JSONObject

// JSON belongs only to the portable test fixture format, not the production form.
private fun JSONObject.text(key: String) = if (isNull(key)) null else getString(key)
private fun JSONObject.number(key: String) = if (isNull(key)) null else getInt(key)
private fun JSONObject.flag(key: String) = if (isNull(key)) null else getBoolean(key)
private fun JSONObject.strings(key: String) = optJSONArray(key)?.let { a -> List(a.length()) { a.getString(it) } }
private fun ModelEditorPolicy.Draft.json() = JSONObject().put("modelId", modelId).put("displayName", displayName)
    .put("contextWindowText", contextWindowText).put("maxTokensText", maxTokensText)
    .put("thinking", thinking).put("hidden", hidden).put("modalities", JSONArray(modalities))
private fun draft(value: JSONObject) = ModelEditorPolicy.Draft(value.getString("modelId"), value.getString("displayName"),
    value.getString("contextWindowText"), value.getString("maxTokensText"), value.getBoolean("thinking"),
    value.getBoolean("hidden"), value.getJSONArray("modalities").let { a -> List(a.length()) { a.getBoolean(it) } })
private fun ModelEditorPolicy.Patch.json(): JSONObject {
    val edits = overrides
    return JSONObject().put("modelId", modelId).put("hidden", hidden).put("reset", reset)
        .put("overrides", JSONObject().put("displayName", edits.displayName).put("contextWindow", edits.contextWindow)
            .put("maxOutputTokens", edits.maxOutputTokens).put("supportsReasoning", edits.supportsReasoning)
            .put("inputs", edits.inputs?.let(::JSONArray)).put("outputs", edits.outputs?.let(::JSONArray)))
}

fun main(args: Array<String>) {
    File(args[0]).forEachLine { line ->
        val input = JSONObject(line)
        val source = input.getJSONObject("entry")
        val base = source.getJSONObject("base")
        val overrides = source.getJSONObject("overrides")
        val entry = ModelEditorPolicy.Entry(ModelEditorPolicy.Model(base.getString("id"), base.getString("displayName"),
            base.number("contextWindow"), base.number("maxOutputTokens"), base.flag("supportsReasoning"),
            base.strings("inputs").orEmpty(), base.strings("outputs").orEmpty()),
            ModelEditorPolicy.Overrides(overrides.text("displayName"), overrides.number("contextWindow"),
                overrides.number("maxOutputTokens"), overrides.flag("supportsReasoning"),
                overrides.strings("inputs"), overrides.strings("outputs")), source.getBoolean("custom"), source.getBoolean("hidden"))
        val state = ModelEditorPolicy.evaluate("seed", entry).draft.json()
        input.optJSONObject("edits")?.let { edits -> edits.keys().forEach { state.put(it, edits.get(it)) } }
        val op = input.getString("operation")
        val result = ModelEditorPolicy.evaluate(op, entry, if (op == "seed") null else draft(state))
        println(JSONObject().put("draft", result.draft.json()).put("exceedsLimit", result.exceedsLimit)
            .put("patch", result.patch?.json() ?: JSONObject.NULL))
    }
}
