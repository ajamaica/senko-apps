package com.usesenko.app.sandbox.offload
import java.io.File
import org.json.JSONObject
import org.json.JSONArray
fun main(args: Array<String>) {
    for (line in File(args[0]).readLines()) {
        val test = JSONObject(line)
        val input = test.getString("input")
        val output = readOptions(input)
        println(JSONObject().put("id",test.getInt("id")).put("output",output))
    }
}

private fun readOptions(input: String): JSONObject {
    fun value(v: Any?): Any = v ?: JSONObject.NULL
    val options = ModelUseOptions(input)
    val raw = options.passthrough; val image = options.image; val chat = options.chat; val config = options.imageConfig
    return JSONObject().put("passthrough", JSONObject().put("active",raw.active).put("endpoint",value(raw.endpoint)).put("method",raw.method)
        .put("headers",JSONObject(raw.headers)).put("body",JSONObject(raw.body)).put("bodyMode",raw.bodyMode).put("warnings",JSONArray(raw.warnings)))
        .put("image",JSONObject().put("body",JSONObject(image.body)).put("headers",JSONObject(image.headers)).put("path",value(image.path)).put("warnings",JSONArray(image.warnings)))
        .put("chat",JSONObject().put("body",JSONObject(chat.body)).put("headers",JSONObject(chat.headers)).put("warnings",JSONArray(chat.warnings)))
        .put("imageConfig",JSONObject().put("prompt",value(config.prompt)).put("n",config.n).put("size",value(config.size)).put("quality",value(config.quality)).put("endpointOverride",value(config.endpointOverride)))
        .put("customEndpoint",value(options.customEndpoint))
}
