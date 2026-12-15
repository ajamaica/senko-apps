package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMMessage
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject

/** Shared image parameters with endpoint-specific override and attachment encoding. */
internal data class OpenAIImageRequest(
    val prompt: String,
    val count: Int,
    val size: String?,
    val quality: String?,
) {
    fun json(model: String, extras: Map<String, Any?>, defaultFormat: Boolean): JSONObject =
        baseJson(model).also { body ->
            if (defaultFormat) body.put("response_format", "b64_json")
            extras.forEach { (key, value) -> body.put(key, value ?: JSONObject.NULL) }
            body.put("model", model)
        }

    fun multipart(
        model: String,
        images: List<LLMMessage.ImagePart>,
        extras: Map<String, Any?>,
        defaultFormat: Boolean,
    ): MultipartBody {
        val builder = MultipartBody.Builder().setType(MultipartBody.FORM)
        fields(model).forEach { (key, value) -> builder.addFormDataPart(key, value.toString()) }
        if (defaultFormat) builder.addFormDataPart("response_format", "b64_json")
        // Multipart retains duplicate scalar fields; model alone is protected.
        extras.forEach { (key, value) ->
            if (key != "model") builder.addFormDataPart(key, value?.toString().orEmpty())
        }
        images.forEachIndexed { index, image ->
            val extension = image.mimeType.substringAfterLast('/', "").ifEmpty { "png" }
            builder.addFormDataPart(
                if (index == 0) "image" else "image[]",
                "image$index.$extension",
                image.data.toRequestBody(image.mimeType.toMediaType()),
            )
        }
        return builder.build()
    }

    fun managed(): JSONObject = baseJson("senko-image")

    fun managedEdit(images: List<LLMMessage.ImagePart>, encode: (ByteArray) -> String?): JSONObject =
        managed().put("images", JSONArray(images.map {
            JSONObject().put("mime_type", it.mimeType).put("data", encode(it.data))
        }))

    private fun baseJson(model: String): JSONObject = JSONObject().also { body ->
        fields(model).forEach { (key, value) -> body.put(key, value) }
    }

    private fun fields(model: String): List<Pair<String, Any>> = listOfNotNull(
        "model" to model,
        "prompt" to prompt,
        "n" to count,
        size?.let { "size" to it },
        quality?.let { "quality" to it },
    )
}
