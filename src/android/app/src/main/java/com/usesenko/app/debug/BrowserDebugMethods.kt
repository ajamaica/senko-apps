package com.usesenko.app.debug

import android.content.Context
import android.util.Base64
import com.usesenko.app.SenkoApp
import com.usesenko.app.browser.BrowserAction
import com.usesenko.app.browser.BrowserActionInput
import com.usesenko.app.browser.BrowserActionResult
import com.usesenko.app.browser.BrowserTabPool
import org.json.JSONArray
import org.json.JSONObject

/** Adapts the browser pool's public action interface to the debug wire schema. */
internal object BrowserDebugMethods {
    private fun pool(context: Context): BrowserTabPool =
        (context.applicationContext as SenkoApp).sharedBrowserTabPool

    private fun tab(context: Context, params: JSONObject): BrowserTabPool.Tab {
        val pool = pool(context)
        val tabs = pool.tabs.value
        if (tabs.isEmpty()) throw RPCException(-32000, "No tabs open")
        if (!params.has("tabId") || params.isNull("tabId")) {
            return tabs.firstOrNull { it.id == pool.selectedTabId.value } ?: tabs.first()
        }
        val id = params.optInt("tabId", -1)
        return tabs.firstOrNull { it.id == id } ?: throw RPCException(-32602, "Tab not found: $id")
    }

    private suspend fun run(tab: BrowserTabPool.Tab, input: BrowserActionInput): BrowserActionResult {
        val response = tab.manager.execute(input)
        if (!response.success) throw RPCException(-32000, response.text)
        return response
    }

    fun listTabs(context: Context): JSONObject {
        val pool = pool(context)
        return JSONObject().put("tabs", JSONArray().apply {
            pool.tabs.value.forEach { tab ->
                put(JSONObject().put("id", tab.id).put("url", tab.manager.currentURL.value)
                    .put("title", tab.manager.pageTitle.value).put("selected", tab.id == pool.selectedTabId.value)
                    .put("inUse", tab.inUse))
            }
        })
    }

    suspend fun pageInfo(context: Context, params: JSONObject): JSONObject {
        val tab = tab(context, params)
        val manager = tab.manager
        val info = manager.execute(BrowserActionInput(BrowserAction.GET_PAGE_INFO))
        // The short field names are the browser action's captured payload contract.
        val script = "JSON.stringify({sx:window.scrollX||0,sy:window.scrollY||0,pw:document.documentElement.scrollWidth||0,ph:document.documentElement.scrollHeight||0,vw:window.innerWidth||0,vh:window.innerHeight||0,rs:document.readyState||''})"
        val raw = manager.execute(BrowserActionInput(BrowserAction.EXECUTE_JS, script = script)).text
        val metrics = runCatching {
            when (val decoded = org.json.JSONTokener(raw).nextValue()) {
                is JSONObject -> decoded
                is String -> JSONObject(decoded)
                else -> JSONObject()
            }
        }.getOrElse { JSONObject() }
        val viewport = JSONObject()
        listOf("scrollX" to "sx", "scrollY" to "sy", "pageWidth" to "pw", "pageHeight" to "ph",
            "viewportWidth" to "vw", "viewportHeight" to "vh").forEach { (output, input) ->
            viewport.put(output, metrics.optInt(input, 0))
        }
        viewport.put("readyState", metrics.optString("rs", ""))
        return JSONObject().put("tabId", tab.id).put("url", manager.currentURL.value)
            .put("title", manager.pageTitle.value).put("isLoading", manager.isLoading.value)
            .put("canGoBack", manager.canGoBack.value).put("canGoForward", manager.canGoForward.value)
            .put("viewport", viewport).put("text", info.text)
    }

    suspend fun executeJS(context: Context, params: JSONObject): JSONObject {
        val script = params.optString("script", "")
        if (script.isEmpty()) throw RPCException(-32602, "Missing 'script' param")
        val result = run(tab(context, params), BrowserActionInput(BrowserAction.EXECUTE_JS, script = script))
        return JSONObject().put("result", result.text)
    }

    private suspend fun text(context: Context, params: JSONObject, action: BrowserAction): JSONObject {
        val tab = tab(context, params)
        val selector = if (action == BrowserAction.GET_TEXT) params.optString("selector", "").ifEmpty { null } else null
        val response = run(tab, BrowserActionInput(action, selector = selector))
        return JSONObject().put("tabId", tab.id).put("text", response.text).put("length", response.text.length)
    }

    suspend fun getReadable(context: Context, params: JSONObject): JSONObject = text(context, params, BrowserAction.GET_READABLE)

    suspend fun getText(context: Context, params: JSONObject): JSONObject = text(context, params, BrowserAction.GET_TEXT)

    suspend fun screenshot(context: Context, params: JSONObject): JSONObject {
        val tab = tab(context, params)
        val response = run(tab, BrowserActionInput(BrowserAction.SCREENSHOT))
        val image = response.base64Image ?: throw RPCException(-32000, "Screenshot returned no image data")
        return JSONObject().put("tabId", tab.id).put("base64", image).put("encoding", "jpeg")
            .put("size", Base64.decode(image, Base64.DEFAULT).size)
    }
}
