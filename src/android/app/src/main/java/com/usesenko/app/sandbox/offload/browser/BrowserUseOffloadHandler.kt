package com.usesenko.app.sandbox.offload

import android.util.Base64
import com.usesenko.app.SenkoApp
import com.usesenko.app.browser.BrowserAction
import com.usesenko.app.browser.BrowserActionInput
import com.usesenko.app.browser.BrowserActionResult
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.browser.CheckoutHold
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.sandbox.RustRuntimeJob
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.service.ToolStatus
import com.usesenko.app.browser.BrowserActionGuard
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.browserHold
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Shell adapter for the shared browser. The request's session does not change browser ownership, but while the person is
 * paying in that chat's browser nothing runs here either: both browsers share the shop's cookies, and so its cart.
 */
class BrowserUseOffloadHandler(private val app: SenkoApp, private val runtime: RustRuntimeJob? = null) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        if (runtime == null && request.runtime != null) return BrowserUseOffloadHandler(app, request.runtime.job).handle(request)
        val argv = request.argv.drop(1)
        val args = OffloadArgs(argv, OffloadOutput.OUTPUT_FLAGS + setOf("help", "h", "with-base64", "reset", "fuzzy"))
        if (argv.isEmpty() || args.hasFlag("help", "h")) return NativeOffloadResult(0, HELP)
        val input = try {
            val json = args.get("json")?.let {
                try { JSONObject(it) } catch (e: Exception) { throw IllegalArgumentException("--json is not valid JSON: ${e.message}") }
            } ?: options(args)
            BrowserActionInput.parse(json.toString()) ?: throw IllegalArgumentException(
                "Invalid browser_use input. Required: 'action' (one of ${BrowserAction.allValues.joinToString()})"
            )
        } catch (e: IllegalArgumentException) {
            return failure(args, "execute", 2, "invalid_args", e.message.orEmpty())
        }
        val hold = request.sessionId?.let(ChatViewModelStore::loaded)?.browserHold ?: CheckoutHold()
        if (hold.isSet) return failure(args, input.action.value, 1, "internal_error", CheckoutHold.NOT_RUN)
        val label = ToolStatus.label(app, "browser_use")
        val detail = when (input.action) {
            BrowserAction.NAVIGATE, BrowserAction.FETCH -> input.url
            BrowserAction.CLICK -> input.selector
            else -> null
        }
        SessionActivityTracker.updateToolStatus(label + (detail?.takeIf { it.isNotBlank() }?.let { " · $it" } ?: ""))
        val result = try {
            runStoppable(SHELL_WAIT_MS, isStopped = { runtime?.isEnded == true }) {
                hold.guard(CheckoutHold.REFUSAL, leftOut = { BrowserActionResult(CheckoutHold.LEFT_OUT, it.success) }) {
                    app.sharedBrowserTabPool.execute(input, singleTab = true)
                }
            }
        } catch (_: TimeoutCancellationException) {
            return failure(args, input.action.value, 1, "internal_error", "browser action timed out")
        } catch (_: CancellationException) {
            return failure(args, input.action.value, 1, "cancelled", "browser action cancelled")
        } catch (_: InterruptedException) {
            return failure(args, input.action.value, 1, "cancelled", "browser action cancelled")
        } catch (e: Exception) {
            return failure(args, input.action.value, 1, "internal_error", e.message ?: "browser action failed")
        }
        if (!result.success) return failure(args, input.action.value, 1, "internal_error", result.text.ifEmpty { "browser action failed" })
        return response(args, input.action.value, 0, "data", media(result, args))
    }

    private fun options(args: OffloadArgs): JSONObject {
        val action = args.positional.firstOrNull() ?: throw IllegalArgumentException("missing <action>. Use --help for usage.")
        val value = JSONObject().put("action", action)
        for (key in listOf("url", "selector", "text", "script", "direction", "user-agent", "item-selector")) {
            args.get(key, key.replace('-', '_'))?.let { value.put(key.replace('-', '_'), it) }
        }
        // Spellings the command accepted before; models still reach for them.
        if (!value.has("user_agent")) args.get("ua")?.let { value.put("user_agent", it) }
        for (key in listOf("coordinate-x", "coordinate-y", "amount", "max-depth", "tab-id", "scroll-count", "timeout")) {
            args.getInt(key, key.replace('-', '_'))?.let { value.put(key.replace('-', '_'), it) }
        }
        if (!value.has("coordinate_x")) args.getInt("x")?.let { value.put("coordinate_x", it) }
        if (!value.has("coordinate_y")) args.getInt("y")?.let { value.put("coordinate_y", it) }
        args.getInt("width")?.let { value.put("viewport_width", it) }
        args.getInt("height")?.let { value.put("viewport_height", it) }
        value.put("reset", args.hasFlag("reset")).put("fuzzy", args.hasFlag("fuzzy"))
        args.get("keywords")?.let { value.put("keywords", JSONArray(it.split(Regex("[,\\s]+")).map(String::trim).filter(String::isNotEmpty))) }
        val cookieFile = args.get("cookies-file", "cookies_file")
        val cookieText = if (cookieFile != null) {
            val file = runtime?.file(cookieFile) ?: SandboxKernel.resolveHostPath(cookieFile)
                ?: throw IllegalArgumentException("--cookies-file: cannot resolve path '$cookieFile'")
            try { file.readText() }
            catch (_: Exception) { throw IllegalArgumentException("--cookies-file: could not read '$cookieFile'") }
        } else args.get("cookies")
        cookieText?.let { value.put("cookies", cookies(it)) }
        return value
    }

    private fun cookies(text: String): JSONArray {
        try { return JSONArray(text) } catch (_: Exception) { /* Try the Netscape interchange format. */ }
        val parsed = JSONArray()
        for (raw in text.lineSequence()) {
            val line = raw.trim()
            val httpOnly = line.startsWith("#HttpOnly_")
            if (line.startsWith('#') && !httpOnly) continue
            val fields = line.removePrefix("#HttpOnly_").split('\t')
            if (fields.size < 7 || fields[5].isEmpty()) continue
            val row = JSONObject().put("name", fields[5]).put("value", fields[6])
                .put("domain", fields[0]).put("path", fields[2])
            if (fields[3].equals("true", ignoreCase = true)) row.put("secure", true)
            if (httpOnly) row.put("http_only", true)
            fields[4].toLongOrNull()?.takeIf { it > 0 }?.let { row.put("expires", it) }
            parsed.put(row)
        }
        if (parsed.length() == 0) throw IllegalArgumentException(COOKIE_ERROR)
        return parsed
    }

    private fun media(result: BrowserActionResult, args: OffloadArgs): JSONObject {
        val data = JSONObject().put("text", result.text).put("success", result.success).put("page_url", result.pageURL)
        val directory = runtime?.file("/var/senko/browser", write = true) ?: SandboxKernel.resolveHostPath("/var/senko/browser")
        directory?.mkdirs()
        if (result.imageFilePath != null) data.put("image_path", result.imageFilePath)
        if (result.base64Image != null) {
            try {
                val target = outputFile(requireNotNull(directory), "screenshot_${System.currentTimeMillis()}.jpg")
                val name = target.name
                target.writeBytes(Base64.decode(result.base64Image, Base64.DEFAULT))
                data.put("image_path", "/var/senko/browser/$name").put("senko_url", "senko://browser/$name")
            } catch (_: Exception) { /* Text output remains available if persistence fails. */ }
        }
        if (args.hasFlag("with-base64")) data.put("image_base64", result.base64Image)
        val bytes = result.fetchedFileData
        val name = result.fetchedFileName?.let(::leafName)
        if (bytes != null && name != null) {
            data.put("fetched_file", name).put("fetched_bytes", bytes.size)
            try {
                val target = outputFile(requireNotNull(directory), name)
                target.writeBytes(bytes)
                data.put("fetched_file", target.name).put("fetched_path", "/var/senko/browser/${target.name}")
                    .put("fetched_senko_url", "senko://browser/${target.name}")
            } catch (_: Exception) { /* Preserve the fetch result even if the file cannot be written. */ }
        }
        return data
    }

    private fun leafName(name: String): String = name.replace('\\', '/').substringAfterLast('/')
        .takeUnless { it.isEmpty() || it == "." || it == ".." } ?: "download.bin"

    private fun outputFile(directory: File, name: String): File {
        val target = File(directory, leafName(name))
        // Keep ordinary overwrites, but never follow an existing symbolic link.
        if (!Files.isSymbolicLink(target.toPath())) return target
        val suffix = target.extension.takeIf(String::isNotEmpty)?.let { ".$it" }.orEmpty()
        val stem = target.name.removeSuffix(suffix)
        var number = 1
        while (true) {
            val candidate = File(directory, "$stem-${number++}$suffix")
            if (!Files.exists(candidate.toPath(), LinkOption.NOFOLLOW_LINKS)) return candidate
        }
    }

    private fun failure(args: OffloadArgs, action: String, exit: Int, code: String, message: String) =
        response(args, action, exit, "error", JSONObject().put("code", code).put("message", message))

    private fun response(args: OffloadArgs, action: String, exit: Int, key: String, value: JSONObject): NativeOffloadResult {
        val date = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US).format(Date())
        val body = JSONObject().put("ok", exit == 0).put("tool", "senko-browser-use").put("action", action)
            .put(key, value).put("timestamp", date)
        return NativeOffloadResult(exit, OffloadOutput.formatBody(body.toString(2), args) + "\n")
    }

    companion object {
        /** The bound on one action; a confirmation card on top of it gets its own [BrowserActionGuard.TIMEOUT_MS]. */
        internal const val ACTION_TIMEOUT_MS = 90_000L

        /**
         * How long the command waits for the pool: the action, plus the tab's lane wait behind another Senko action (one
         * whose card is up, [BrowserTabPool.TAB_BUSY_WAIT_MS]), plus the time a card may wait in the queue behind another
         * ([BrowserActionGuard.QUEUE_MS]), plus the card's own time to answer ([BrowserActionGuard.TIMEOUT_MS]). Shorter,
         * a queued card would lose answer time to the shell's limit and the model would hear "timed out" instead of
         * "The user didn't answer". iOS twin: BrowserUseTool.waitSeconds.
         */
        internal const val SHELL_WAIT_MS =
            ACTION_TIMEOUT_MS + BrowserTabPool.TAB_BUSY_WAIT_MS + BrowserActionGuard.QUEUE_MS + BrowserActionGuard.TIMEOUT_MS

        /**
         * Runs [block] on this invocation thread for at most [timeoutMs], cancelling it once [isStopped] (polled every
         * [pollMs]: the guest ended the command) or the thread is interrupted (a stopped session, runBlocking's own
         * rule). Structured, so a confirmation card [block] waits on goes away and a late Allow can't act for a run that
         * no longer exists (R14 I1). Throws [TimeoutCancellationException] on time, [CancellationException] when stopped
         * and [InterruptedException] when interrupted.
         */
        internal fun <T> runStoppable(timeoutMs: Long, isStopped: () -> Boolean, pollMs: Long = 250, block: suspend () -> T): T = runBlocking {
            val work = async { withTimeout(timeoutMs) { block() } }
            val watcher = launch {
                while (isActive) {
                    if (isStopped()) { work.cancel(CancellationException("browser action stopped")); return@launch }
                    delay(pollMs)
                }
            }
            try { work.await() } finally { watcher.cancel() }
        }

        private val HELP = """
            senko-browser-use - drive the app's built-in browser from the shell.

            Usage:
              senko-browser-use <action> [options]
              senko-browser-use --json '<object>'
              senko-browser-use --help

            Actions:
              navigate             --url <url>
              screenshot           (no options)
              click                --selector <css>, or --coordinate-x <n> --coordinate-y <n>
              type                 --selector <css> --text <text>
              get_text             [--selector <css>]
                                   Without --selector it returns the text of the page body.
              scroll               [--selector <css>] [--direction up|down] [--amount <pixels>]
                                   Defaults: down, 500 pixels.
              get_page_info        (no options)
              execute_js           --script <javascript>
                                   The script runs as the body of a function, so it gives a
                                   value back only through return.
              find_elements        --selector <css>
              hover                --selector <css>
              get_readable         (no options)
              set_user_agent       --user-agent mobile_chrome|desktop_chrome|custom
                                   Default: mobile_chrome.
              set_viewport         --width <n> --height <n>, or --reset
              get_backbone         [--max-depth <n>]
                                   Default depth: 5.
              fetch                --url <url>
              new_tab              [--url <url>]
              close_tab            [--tab-id <n>]
              list_tabs            (no options)
              get_cookies          [--keywords <list>] [--fuzzy]
                                   Without --keywords every cookie of the page is listed. With
                                   them, a cookie is kept when its name equals one of the
                                   keywords; with --fuzzy, when its name contains all of them.
                                   Letter case is ignored.
              set_cookies          --cookies '<json array>', or --cookies-file <path>
              scroll_and_collect   --item-selector <css> [--scroll-count <n>] [--keywords <list>]
                                   Scroll count: default 3, at most 100. With --keywords only
                                   items whose text contains one of them are kept.
              wait_for_dom_stable  [--timeout <milliseconds>]
                                   Default: 5000.

            Options:
              --tab-id <n>     The tab to act on (default: the active tab)
              --json <object>  The whole input as one JSON object, with the same fields as the
                               browser_use tool. It replaces the action word, the action
                               options and --tab-id; see the notes for the key names.
              --with-base64    Also put image_base64 in a screenshot's output. Off by default,
                               because screenshots are saved under /var/senko/browser/
              --compact        Print the JSON on one line
              -q, --quiet      Print only the data object, or for an error only the error object
              -h, --help       Show this help
              Options can also be written --name=value; that is the way to pass a value that
              starts with -.

            Output:
              A JSON envelope. Its data object can hold:
                text               the readable result
                success            whether the action worked
                page_url           the page the tab is on
                image_path         for screenshot: guest path of the saved JPEG, under
                                   /var/senko/browser/. For other actions see the notes.
                senko_url          for screenshot: senko://browser/<filename>, a stable
                                   reference for image-reading tools
                image_base64       the image itself, only with --with-base64
                fetched_file       for fetch: the downloaded file's name
                fetched_path       for fetch: the file's guest path
                fetched_senko_url  for fetch: the file's senko:// link

            Notes:
              - Images: only screenshot saves a JPEG under /var/senko/browser/ and returns
                that guest path as image_path, together with senko_url. navigate, click,
                type, scroll and hover return, when a snapshot could be taken, an
                image_path in the app's own cache on the host, which the sandbox cannot
                read, and no senko_url. Run screenshot to get an image file the guest
                can use.
              - --keywords takes one value: words separated by commas or whitespace, for
                example --keywords "session,token".
              - Keys inside the --json object are the option names with underscores, such as
                coordinate_x, user_agent, max_depth, tab_id, item_selector and scroll_count.
                Two differ more: --width and --height are viewport_width and viewport_height.
                keywords is an array of strings, cookies an array of objects, and reset and
                fuzzy are booleans.
              - Cookies: --cookies takes a JSON array of cookie objects; --cookies-file takes
                the path of a file that holds the same array. Each object needs name and
                value. Optional fields: domain (default: the current page's host), path
                (default /), secure, http_only, expires (Unix seconds). The aliases httpOnly,
                expirationDate and sameSite are accepted. --cookies-file also reads a Netscape
                cookies.txt export (tab separated). Prefer the file: quotes and braces reach
                the command intact that way. Example array:
                  [{"name": "sid", "value": "abc123", "domain": ".example.com", "secure": true}]

            Examples:
              senko-browser-use navigate --url https://example.com
              senko-browser-use screenshot
              senko-browser-use click --selector "button.submit"
              senko-browser-use type --selector "input[name=q]" --text "weather today"
              senko-browser-use execute_js --script "return document.title"
              senko-browser-use --json '{"action": "navigate", "url": "https://example.com"}'
        """.trimIndent() + "\n"
        private const val COOKIE_ERROR = "--cookies (or --cookies-file content) must be a JSON ARRAY of cookie objects, or a Netscape cookies.txt file. JSON object fields: name + value (required); optional domain (defaults to current page host), path (defaults to \"/\"), secure (bool), http_only (bool, alias httpOnly), expires (unix seconds, alias expirationDate), sameSite. e.g. '[{\"name\":\"sid\",\"value\":\"abc\",\"domain\":\".x.com\",\"secure\":true}]'. If the shell is mangling the quotes, write the JSON array to a file and pass --cookies-file <path>."
    }
}
