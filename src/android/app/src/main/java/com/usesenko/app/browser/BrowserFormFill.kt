package com.usesenko.app.browser

import org.json.JSONObject

/** One fill_form field: a label, placeholder, name or CSS selector, and the value to put in it. iOS twin: BrowserFillField. */
data class BrowserFillField(val field: String, val value: String)

/**
 * What the fill script did with one field (src/shared/browser/fixtures/fill-form-cases.json): [result] is `filled` (with
 * the field's [value] after the fill), `notFound`, `passwordField` or `paymentField`. iOS twin: BrowserFillResult.
 */
data class BrowserFillResult(val field: String, val result: String, val value: String? = null) {
    companion object {
        const val FILLED = "filled"
        const val NOT_FOUND = "notFound"
        const val PASSWORD_FIELD = "passwordField"
        const val PAYMENT_FIELD = "paymentField"

        /** The script's `{"results":[…]}`, or null when it isn't that. */
        fun parse(json: String?): List<BrowserFillResult>? = runCatching {
            val results = JSONObject(json ?: return null).getJSONArray("results")
            List(results.length()) {
                val item = results.getJSONObject(it)
                BrowserFillResult(item.getString("field"), item.getString("result"), if (item.isNull("value")) null else item.getString("value"))
            }
        }.getOrNull()
    }
}

/**
 * Whether a `browser_use` click or Enter would submit a form, and whether that form has a password or payment field
 * (src/shared/browser/fixtures/submit-intent-cases.json `_rule`). The confirmations (Task 8) read it before the action
 * runs. iOS twin: BrowserSubmitIntent (SenkoBrowser/BrowserActionModel.swift).
 */
data class BrowserSubmitIntent(val submits: Boolean, val sensitive: Boolean, val label: String?) {
    companion object {
        /** What a page that didn't answer gets: treated as a submit, so Senko asks rather than submits unasked. */
        val UNKNOWN = BrowserSubmitIntent(submits = true, sensitive = false, label = null)

        /** A `type` presses Enter when its text ends with a line break. */
        fun pressesEnter(text: String?): Boolean = text != null && (text.endsWith('\n') || text.endsWith('\r'))

        /** The script's `{"submits","sensitive","label"}`, or null when it isn't that. */
        fun parse(json: String?): BrowserSubmitIntent? = runCatching {
            val obj = JSONObject(json ?: return null)
            BrowserSubmitIntent(obj.getBoolean("submits"), obj.getBoolean("sensitive"), if (obj.isNull("label")) null else obj.getString("label"))
        }.getOrNull()
    }
}
