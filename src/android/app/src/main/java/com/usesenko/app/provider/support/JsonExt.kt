package com.usesenko.app.provider

import org.json.JSONObject

/** A JSON null behaves like an absent string on both Android and JVM JSON. */
fun JSONObject.safeOptString(key: String, fallback: String = ""): String =
    if (isNull(key)) fallback else optString(key, fallback)
