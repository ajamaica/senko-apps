package com.usesenko.app.sandbox.offload

import org.json.JSONObject

/** JSONObject casts and JNI transport. All option policy is implemented in Rust. */
internal class ModelUseOptions(input: String) {
    internal val snapshot: JSONObject
    data class Extras(val body: Map<String, Any?>, val headers: Map<String, String>, val path: String?, val warnings: List<String>)
    data class Passthrough(val active: Boolean, val endpoint: String?, val method: String,
        val headers: Map<String, String>, val body: Map<String, Any?>, val bodyMode: String, val warnings: List<String>)
    data class ImageConfig(val prompt: String?, val n: Int, val size: String?, val quality: String?, val endpointOverride: String?)

    init {
        val parsed = try { if (input.trim().startsWith("{")) JSONObject(input.trim()) else JSONObject() }
                     catch (_: org.json.JSONException) { JSONObject() }
        fun facts(obj: JSONObject): JSONObject = JSONObject().apply {
            for (key in listOf("prompt", "n", "number_of_images", "size", "image_size", "quality", "image_endpoint", "endpoint", "endpoint_path")) {
                if (!obj.has(key) || obj.isNull(key)) continue
                val casts = JSONObject()
                val text = obj.optString(key, "")
                casts.put("text", text).put("trimmed", text.trim())
                // optInt and getInt differ for decimal strings on host org.json.
                // Two fallbacks distinguish a failed cast from every valid Int.
                val integer = obj.optInt(key, Int.MIN_VALUE)
                if (integer != Int.MIN_VALUE || obj.optInt(key, Int.MAX_VALUE) == Int.MIN_VALUE) {
                    casts.put("integer", integer)
                }
                put(key, casts)
            }
        }
        val packet = JSONObject().put("input", parsed).put("facts", JSONObject()
            .put("root", facts(parsed)).put("generation", facts(parsed.optJSONObject("generation_config") ?: JSONObject()))
            .put("passthrough", facts(parsed.optJSONObject("passthrough") ?: JSONObject())))
        snapshot = JSONObject(String(NativeModelOptions.call(2, packet.toString().toByteArray(Charsets.UTF_8)), Charsets.UTF_8))
    }
    val passthrough: Passthrough get() = snapshot.getJSONObject("passthrough").let {
        Passthrough(it.getBoolean("active"), it.text("endpoint"), it.getString("method"), it.headers(),
            it.body(), it.getString("bodyMode"), it.warnings())
    }
    val chat: Extras get() = extras("chat")
    val image: Extras get() = extras("image")
    val imageConfig: ImageConfig get() = snapshot.getJSONObject("imageConfig").let {
        ImageConfig(it.text("prompt"), it.getInt("n"), it.text("size"), it.text("quality"), it.text("endpointOverride"))
    }
    val customEndpoint: String? get() = snapshot.text("customEndpoint")
    private fun extras(key: String) = snapshot.getJSONObject(key).let { Extras(it.body(), it.headers(), it.text("path"), it.warnings()) }
    private fun JSONObject.text(key: String): String? = if (isNull(key)) null else getString(key)
    private fun JSONObject.body(): Map<String, Any?> = getJSONObject("body").let { body -> body.keys().asSequence().associateWith { body.get(it) } }
    private fun JSONObject.headers(): Map<String, String> = getJSONObject("headers").let { headers -> headers.keys().asSequence().associateWith { headers.getString(it) } }
    private fun JSONObject.warnings(): List<String> = getJSONArray("warnings").let { array -> (0 until array.length()).map { array.getString(it) } }
}

internal object NativeModelOptions {
    init { System.loadLibrary("senko_core_jni") }
    external fun call(platform: Int, input: ByteArray): ByteArray
}
