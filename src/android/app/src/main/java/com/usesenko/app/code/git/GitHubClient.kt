package com.usesenko.app.code.git

import com.usesenko.app.provider.SenkoUserAgent
import java.io.IOException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import okhttp3.Call
import okhttp3.Callback
import okhttp3.CookieJar
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okio.Buffer

/**
 * GitHub's REST API for Code: the account behind the token, its repositories, pull requests, a commit's check runs and
 * the context of a failed check. It talks to `https://api.github.com` only, following a redirect (at most
 * [MAX_REDIRECTS], https only) to wherever GitHub sends it, such as the signed host a job log lives on; the token goes
 * with a request only while every hop stays on api.github.com. OkHttp's own redirects, cookies and cache are off, so
 * every hop passes here. The token is read from [token] for each request, never kept, and never logged, nor are
 * headers, URLs, names or bodies. Called from card taps, the Git tab and [CodeChecksModel], never from an agent-visible
 * shell. iOS twin: Code/Git/GitHubClient.swift.
 */
class GitHubClient(
    private val token: () -> String?,
    client: OkHttpClient,
    private val now: () -> Long = System::currentTimeMillis,
) : GitHubChecksSource {
    private val http = client.newBuilder()
        .followRedirects(false).followSslRedirects(false)
        .cookieJar(CookieJar.NO_COOKIES).cache(null)
        .build()

    // Account

    /** The account (GET /user) and its commit email (GET /user/emails; a fine-grained token may not see it: noreply). */
    suspend fun account(): GitHubAccount {
        val bearer = currentToken()
        val (body, response) = send(get("/user"), bearer)
        val user = parse(body) as? JsonObject ?: throw GitHubFailure.BadResponse
        val login = user.string("login")?.takeIf(GitHubNames::isOwner) ?: throw GitHubFailure.BadResponse
        val id = user.long("id") ?: throw GitHubFailure.BadResponse
        val kind = if (bearer.startsWith("github_pat_")) GitHubAccount.TokenKind.FINE_GRAINED else GitHubAccount.TokenKind.CLASSIC
        val scopes = response.header("X-OAuth-Scopes")?.split(',')?.map { it.trim() }?.filter { it.isNotEmpty() }?.toSet()
        val email = publicEmail(bearer) ?: GitHubAccount.noreplyEmail(id, login)
        return GitHubAccount(login, user.string("name")?.takeIf { it.isNotEmpty() }, id, email, kind,
            if (kind == GitHubAccount.TokenKind.CLASSIC) scopes else null)
    }

    /** The primary, verified address when it is public; null otherwise or when GitHub won't say. */
    private suspend fun publicEmail(token: String): String? {
        val body = try {
            send(get("/user/emails"), token).first
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: GitHubFailure) {
            return null
        }
        val primary = (parse(body) as? JsonArray)?.mapNotNull { it as? JsonObject }?.firstOrNull { it.bool("primary") == true }
            ?: return null
        if (primary.bool("verified") != true || primary.string("visibility") != "public") return null
        return primary.string("email")?.takeIf(GitHubNames::isEmail)
    }

    // Repositories

    /** One page of the account's repositories, most recently pushed first (100 a page), and the next page's number. */
    suspend fun repos(page: Int): GitHubRepoPage {
        if (page < 1) throw GitHubFailure.InvalidRequest
        val (body, response) = send(get("/user/repos", "per_page" to "100", "sort" to "pushed", "page" to page.toString()), currentToken())
        val list = parse(body) as? JsonArray ?: throw GitHubFailure.BadResponse
        return GitHubRepoPage(list.mapNotNull(::repo), nextPage(response.header("Link")))
    }

    /** One repository (GET /repos/{owner}/{repo}), with whether the account may push. */
    suspend fun repository(owner: String, repo: String): GitHubRepo {
        val path = repoPath(owner, repo)
        val (body, _) = send(get(path), currentToken())
        return repo(parse(body) ?: throw GitHubFailure.BadResponse) ?: throw GitHubFailure.BadResponse
    }

    /** Throws [GitHubFailure.NoPushAccess] unless the account may push to the repository. */
    suspend fun requirePushAccess(owner: String, repo: String) {
        val found = repository(owner, repo)
        if (found.canPush != true) throw GitHubFailure.NoPushAccess(found.fullName)
    }

    // Pull requests

    /** Opens a pull request from [head] into [base]. One already open for the branch is [GitHubFailure.PrExists]. */
    suspend fun createPullRequest(owner: String, repo: String, title: String, body: String, head: String, base: String): GitHubPull {
        val path = repoPath(owner, repo) + "/pulls"
        if (!GitHubNames.isBranch(head) || !GitHubNames.isBranch(base) || title.isBlank() ||
            title.toByteArray().size > 1024 || body.toByteArray().size > 65_536) throw GitHubFailure.InvalidRequest
        val bearer = currentToken()
        val json = buildJsonObject { put("title", title); put("body", body); put("head", head); put("base", base) }
        val request = get(path).newBuilder().post(json.toString().toRequestBody(JSON_TYPE)).build()
        return try {
            val (answer, _) = send(request, bearer)
            pull(parse(answer) as? JsonObject ?: throw GitHubFailure.BadResponse) ?: throw GitHubFailure.BadResponse
        } catch (unprocessable: GitHubFailure.Http) {
            if (unprocessable.status != 422) throw unprocessable
            throw existingPull(path, owner, head, base, bearer)
        }
    }

    /** After a 422: the open pull request for the branch ([GitHubFailure.PrExists]), else the 422 itself. */
    private suspend fun existingPull(path: String, owner: String, head: String, base: String, token: String): GitHubFailure {
        val found = try {
            val (body, _) = send(get(path, "head" to "$owner:$head", "base" to base, "state" to "open", "per_page" to "1"), token)
            ((parse(body) as? JsonArray)?.firstOrNull() as? JsonObject)?.let(::pull)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: GitHubFailure) {
            null
        }
        return found?.let { GitHubFailure.PrExists(it.htmlUrl) } ?: GitHubFailure.Http(422)
    }

    /**
     * The commit [branch] is at on GitHub (GET /repos/{owner}/{repo}/branches/{branch}), or null when GitHub has no such
     * branch (404). A pull request card opens only while this is exactly the commit it shows.
     */
    suspend fun branchHead(owner: String, repo: String, branch: String): String? {
        if (!GitHubNames.isBranch(branch)) throw GitHubFailure.InvalidRequest
        val path = repoPath(owner, repo) + "/branches/" + GitHubNames.encodeSegment(branch)
        val body = try {
            send(get(path), currentToken()).first
        } catch (missing: GitHubFailure.Http) {
            if (missing.status == 404) return null
            throw missing
        }
        val sha = ((parse(body) as? JsonObject)?.get("commit") as? JsonObject)?.string("sha") ?: throw GitHubFailure.BadResponse
        if ((sha.length != 40 && sha.length != 64) || sha.any { it !in '0'..'9' && it !in 'a'..'f' }) throw GitHubFailure.BadResponse
        return sha
    }

    // Checks

    /** The check runs of [ref] (a branch or commit). With the previous answer's [etag], null means nothing changed (304). */
    override suspend fun checkRuns(owner: String, repo: String, ref: String, etag: String?): GitHubCheckRuns? = withContext(Dispatchers.IO) {
        // Off the caller's thread (the checks poll from the main one): the token's read and the answer's parse included.
        checkRunsNow(owner, repo, ref, etag)
    }

    private suspend fun checkRunsNow(owner: String, repo: String, ref: String, etag: String?): GitHubCheckRuns? {
        if (!GitHubNames.isBranch(ref)) throw GitHubFailure.InvalidRequest
        val path = repoPath(owner, repo) + "/commits/" + GitHubNames.encodeSegment(ref) + "/check-runs"
        var request = get(path, "per_page" to "100")
        if (etag != null && GitHubNames.isHeaderValue(etag)) request = request.newBuilder().header("If-None-Match", etag).build()
        val (body, response) = send(request, currentToken(), notModified = true)
        if (response.code == 304) return null
        val list = (parse(body) as? JsonObject)?.get("check_runs") as? JsonArray ?: throw GitHubFailure.BadResponse
        return GitHubCheckRuns(list.mapNotNull(::checkRun), response.header("ETag"))
    }

    /**
     * What Senko reads to fix a failed check: the run's title and summary, its annotations and the last [LOG_LINES] lines
     * of its job log (GitHub Actions only), as plain text (no colour codes, controls or invisible characters),
     * [MAX_CONTEXT_BYTES] at most. A log GitHub no longer has is left out. Model-only text (English, l10n-ok).
     */
    suspend fun failureContext(owner: String, repo: String, run: GitHubCheckRun): String = withContext(Dispatchers.IO) {
        failureContextNow(owner, repo, run)
    }

    private suspend fun failureContextNow(owner: String, repo: String, run: GitHubCheckRun): String {
        val repoPath = repoPath(owner, repo)
        val bearer = currentToken()
        var head = "Check run \"${plain(run.name)}\" (${plain(run.conclusion ?: run.status)})"
        run.title?.let(::plain)?.takeIf { it.isNotEmpty() }?.let { head += "\n" + it }
        run.summary?.let(::plain)?.takeIf { it.isNotEmpty() }?.let { head += "\n" + clip(it, 2048) }
        var notes = emptyList<String>()
        if (run.annotationsCount > 0) {
            val (body, _) = send(get("$repoPath/check-runs/${run.id}/annotations", "per_page" to MAX_ANNOTATIONS.toString()), bearer)
            notes = (parse(body) as? JsonArray)?.mapNotNull(::annotation).orEmpty()
        }
        val log = if (run.appSlug != "github-actions") null else try {
            logTail("$repoPath/actions/jobs/${run.id}/logs", bearer)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: GitHubFailure) {
            if (failure is GitHubFailure.NotSignedIn || failure is GitHubFailure.RateLimited) throw failure
            null
        }
        return context(head, notes, log)
    }

    /** The job log's last lines: its end is asked for (`Range`), at most [MAX_LOG_BYTES] read; timestamps removed. */
    private suspend fun logTail(path: String, token: String): List<String> {
        val request = get(path).newBuilder().header("Range", "bytes=-$LOG_TAIL_BYTES").build()
        val (body, response) = send(request, token, tail = LOG_TAIL_BYTES)
        var text = body.toString(Charsets.UTF_8)
        // A partial answer, or a cut tail, starts mid-line.
        if (response.code == 206 || body.size >= LOG_TAIL_BYTES) text = text.substringAfter('\n', text)
        return text.split('\n').map { plain(droppingTimestamp(it)) }.dropLastWhile { it.isEmpty() }
    }

    // Transport

    private fun currentToken(): String {
        val value = token()?.trim()
        if (value.isNullOrEmpty() || value.length > 1024 || value.any { it.code !in 33..126 }) throw GitHubFailure.NotSignedIn
        return value
    }

    private fun get(path: String, vararg query: Pair<String, String>): Request {
        val text = API_BASE + path + if (query.isEmpty()) "" else
            "?" + query.joinToString("&") { (name, value) -> GitHubNames.encodeQuery(name) + "=" + GitHubNames.encodeQuery(value) }
        val url = text.toHttpUrlOrNull() ?: throw GitHubFailure.InvalidRequest
        return Request.Builder().url(url).get()
            .header("Accept", "application/vnd.github+json")
            .header("X-GitHub-Api-Version", API_VERSION)
            .header("User-Agent", SenkoUserAgent.DEFAULT)
            .build()
    }

    /**
     * Sends [request] with the token, following redirects by hand: https only, the token dropped once a hop leaves
     * api.github.com. Maps GitHub's failures. With [tail], only the answer's last [tail] bytes are kept (at most
     * [MAX_LOG_BYTES] read); otherwise an answer over [MAX_RESPONSE_BYTES] is [GitHubFailure.BadResponse].
     */
    private suspend fun send(request: Request, token: String, notModified: Boolean = false, tail: Int? = null): Pair<ByteArray, Response> {
        var current = request.newBuilder().header("Authorization", "Bearer $token").build()
        for (hop in 0..MAX_REDIRECTS) {
            val response = await(http.newCall(current))
            val body = try {
                withContext(Dispatchers.IO) { read(response, tail) }
            } catch (failure: IOException) {
                throw GitHubFailure.Network
            } finally {
                response.close()
            }
            if (response.code in REDIRECTS) {
                val next = response.header("Location")?.let { current.url.resolve(it) }
                if (hop == MAX_REDIRECTS || next == null || !next.isHttps || next.host.isEmpty() ||
                    next.username.isNotEmpty() || next.password.isNotEmpty()) throw GitHubFailure.BadResponse
                val builder = current.newBuilder().url(next)
                if (response.code == 303) builder.get()
                // The token stays only on https to api.github.com on its own port, hop after hop: another host or port (the
                // same host name on 8443 is another server) drops it.
                if (!isApi(next) || !isApi(current.url)) {
                    builder.removeHeader("Authorization")
                }
                current = builder.build()
                continue
            }
            if (notModified && response.code == 304) return body to response
            check(response)
            return body to response
        }
        throw GitHubFailure.BadResponse
    }

    private fun isApi(url: okhttp3.HttpUrl): Boolean = url.isHttps && url.host.equals(API_HOST, ignoreCase = true) && url.port == 443

    private fun read(response: Response, tail: Int?): ByteArray {
        val source = response.body?.source() ?: return ByteArray(0)
        if (tail == null) {
            val buffer = Buffer()
            while (source.read(buffer, 8192) != -1L) if (buffer.size > MAX_RESPONSE_BYTES) throw GitHubFailure.BadResponse
            return buffer.readByteArray()
        }
        val kept = Buffer()
        var total = 0L
        while (true) {
            val count = source.read(kept, 8192)
            if (count == -1L) break
            total += count
            if (kept.size > tail * 2L) kept.skip(kept.size - tail)
            if (total > MAX_LOG_BYTES) break
        }
        if (kept.size > tail) kept.skip(kept.size - tail)
        return kept.readByteArray()
    }

    /** 2xx passes; 401 is not signed in; a spent rate limit (403/429) waits for GitHub's reset. */
    private fun check(response: Response) {
        val status = response.code
        if (status in 200..299) return
        if (status == 401) throw GitHubFailure.NotSignedIn
        if (status == 403 || status == 429) {
            if (response.header("X-RateLimit-Remaining") == "0") {
                val reset = response.header("X-RateLimit-Reset")?.toLongOrNull()?.times(1000)
                throw GitHubFailure.RateLimited(reset ?: (now() + 60_000))
            }
            response.header("Retry-After")?.toLongOrNull()?.let { throw GitHubFailure.RateLimited(now() + it.coerceIn(1, 3600) * 1000) }
            if (status == 429) throw GitHubFailure.RateLimited(now() + 60_000)
        }
        throw GitHubFailure.Http(status)
    }

    private suspend fun await(call: Call): Response = suspendCancellableCoroutine { continuation ->
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (continuation.isActive) continuation.resumeWithException(GitHubFailure.Network)
            }

            override fun onResponse(call: Call, response: Response) {
                if (continuation.isActive) continuation.resume(response) else response.close()
            }
        })
    }

    // Decoding

    private fun parse(bytes: ByteArray): JsonElement? = runCatching { Json.parseToJsonElement(bytes.toString(Charsets.UTF_8)) }.getOrNull()

    private fun repo(value: JsonElement): GitHubRepo? {
        val item = value as? JsonObject ?: return null
        val id = item.long("id") ?: return null
        val name = item.string("name") ?: return null
        val fullName = item.string("full_name") ?: return null
        val owner = (item["owner"] as? JsonObject)?.string("login") ?: return null
        if (!GitHubNames.isOwner(owner) || !GitHubNames.isRepo(name) || fullName != "$owner/$name") return null
        val branch = item.string("default_branch")?.takeIf(GitHubNames::isBranch) ?: "main"
        return GitHubRepo(id, name, fullName, owner, item.bool("private") ?: false, branch, item.httpsUrl("html_url"),
            (item["permissions"] as? JsonObject)?.bool("push"), item.string("pushed_at"))
    }

    private fun pull(item: JsonObject): GitHubPull? {
        val number = item.long("number") ?: return null
        val url = item.httpsUrl("html_url") ?: return null
        val head = (item["head"] as? JsonObject)?.string("ref") ?: return null
        val base = (item["base"] as? JsonObject)?.string("ref") ?: return null
        return GitHubPull(number.toInt(), url, item.string("state") ?: "open", item.string("title").orEmpty(), head, base,
            item.bool("draft") ?: false)
    }

    private fun checkRun(value: JsonElement): GitHubCheckRun? {
        val item = value as? JsonObject ?: return null
        val output = item["output"] as? JsonObject
        return GitHubCheckRun(
            id = item.long("id") ?: return null,
            name = item.string("name") ?: return null,
            status = item.string("status") ?: return null,
            conclusion = item.string("conclusion"),
            htmlUrl = item.httpsUrl("html_url"),
            detailsUrl = item.httpsUrl("details_url"),
            appSlug = (item["app"] as? JsonObject)?.string("slug"),
            title = output?.string("title"),
            summary = output?.string("summary"),
            annotationsCount = output?.long("annotations_count")?.coerceIn(0, Int.MAX_VALUE.toLong())?.toInt() ?: 0,
        )
    }

    /** `path:line: level: title: message`, plain text, 600 bytes at most. */
    private fun annotation(value: JsonElement): String? {
        val item = value as? JsonObject ?: return null
        val message = item.string("message") ?: return null
        var line = plain(item.string("path").orEmpty())
        item.long("start_line")?.let { line += ":$it" }
        line += ": " + plain(item.string("annotation_level") ?: "notice")
        item.string("title")?.takeIf { it.isNotEmpty() }?.let { line += ": " + plain(it) }
        line += ": " + plain(message).replace('\n', ' ')
        return clip(line, 600)
    }

    companion object {
        const val API_HOST = "api.github.com"
        const val API_BASE = "https://api.github.com"
        /** A classic token with what Code needs, for a classic token that lacks a scope. */
        const val NEW_TOKEN_URL = "https://github.com/settings/tokens/new?scopes=repo,workflow&description=Senko%20Code"
        /** The integration catalog's page (`tokenURL` in src/shared/integrations/catalog.json): a fine-grained token. */
        const val FINE_GRAINED_TOKEN_URL = "https://github.com/settings/personal-access-tokens/new"
        const val API_VERSION = "2022-11-28"
        const val MAX_REDIRECTS = 3
        /** Largest JSON answer read. */
        const val MAX_RESPONSE_BYTES = 8L shl 20
        /** The failure context's size at most, and the log lines it ends with. */
        const val MAX_CONTEXT_BYTES = 16 shl 10
        const val LOG_LINES = 200
        /** How much of a job log is asked for (its end) and read at most. */
        const val LOG_TAIL_BYTES = 256 shl 10
        const val MAX_LOG_BYTES = 32L shl 20
        const val MAX_ANNOTATIONS = 50
        private val REDIRECTS = setOf(301, 302, 303, 307, 308)
        private val JSON_TYPE = "application/json; charset=utf-8".toMediaType()

        /** The page to make a token on: the classic one only for a classic token that lacks a scope. */
        fun tokenUrl(account: GitHubAccount?): String =
            if (account != null && account.tokenKind == GitHubAccount.TokenKind.CLASSIC && account.missingScopes.isNotEmpty()) {
                NEW_TOKEN_URL
            } else {
                FINE_GRAINED_TOKEN_URL
            }

        /** Joins the parts within [MAX_CONTEXT_BYTES]: head and annotations first (6 KiB at most), then the log's last lines. */
        fun context(head: String, annotations: List<String>, log: List<String>?): String {
            var top = clip(head, 3072)
            if (annotations.isNotEmpty()) top += "\n\nAnnotations:\n" + annotations.joinToString("\n")
            top = clip(top, 6144)
            if (log == null) return "$top\n\nLog unavailable."
            val lines = ArrayDeque(log.takeLast(LOG_LINES))
            val room = MAX_CONTEXT_BYTES - top.toByteArray().size - 64
            var size = lines.sumOf { it.toByteArray().size + 1 }
            while (size > room && lines.isNotEmpty()) size -= lines.removeFirst().toByteArray().size + 1
            if (lines.isEmpty() && log.isNotEmpty()) lines += clip(log.last(), maxOf(0, room))
            return clip("$top\n\nLast ${lines.size} log lines:\n" + lines.joinToString("\n"), MAX_CONTEXT_BYTES)
        }

        /** Next page from a `Link` header's `rel="next"`. */
        fun nextPage(link: String?): Int? {
            for (part in link?.split(',').orEmpty()) {
                val pieces = part.split(';').map { it.trim() }
                if (pieces.size < 2 || "rel=\"next\"" !in pieces.drop(1)) continue
                val url = pieces[0].removeSurrounding("<", ">").takeIf { it != pieces[0] }?.toHttpUrlOrNull() ?: continue
                return url.queryParameter("page")?.toIntOrNull()?.takeIf { it >= 1 } ?: continue
            }
            return null
        }

        /** Text without terminal escapes, control characters (but newline and tab), or bidi and zero-width characters. */
        fun plain(text: String): String {
            val out = StringBuilder(text.length)
            var index = 0
            while (index < text.length) {
                val point = text.codePointAt(index)
                index += Character.charCount(point)
                if (point == 0x1B) {
                    if (index >= text.length) break
                    val kind = text[index++]
                    if (kind == '[') {
                        while (index < text.length && text[index].code !in 0x40..0x7E) index++
                        index++
                    } else if (kind == ']') {
                        while (index < text.length) {
                            val next = text[index++]
                            if (next.code == 0x07) break
                            if (next.code == 0x1B) { index++; break }
                        }
                    }
                    continue
                }
                if (point == '\n'.code || point == '\t'.code) { out.append(point.toChar()); continue }
                val type = Character.getType(point)
                if (type == Character.CONTROL.toInt() || type == Character.FORMAT.toInt() ||
                    type == Character.LINE_SEPARATOR.toInt() || type == Character.PARAGRAPH_SEPARATOR.toInt()) continue
                out.appendCodePoint(point)
            }
            return out.toString()
        }

        /** GitHub prefixes each log line with an ISO time (`2026-11-29T10:00:00.0000000Z `): dropped. */
        fun droppingTimestamp(line: String): String {
            val z = line.indexOf('Z')
            if (z < 19 || z > 38 || line.length < z + 2 || line[z + 1] != ' ' || line[4] != '-' || line[10] != 'T') return line
            if (!line.substring(0, z).all { it.isDigit() || it in "-:.T" }) return line
            return line.substring(z + 2)
        }

        /** At most [bytes] of UTF-8, cut at a character. */
        fun clip(text: String, bytes: Int): String {
            if (text.toByteArray().size <= bytes) return text
            val out = StringBuilder()
            var size = 0
            var index = 0
            while (index < text.length) {
                val point = text.codePointAt(index)
                val length = String(Character.toChars(point)).toByteArray().size
                if (size + length > bytes) break
                out.appendCodePoint(point)
                size += length
                index += Character.charCount(point)
            }
            return out.toString()
        }

        fun repoPath(owner: String, repo: String): String {
            if (!GitHubNames.isOwner(owner) || !GitHubNames.isRepo(repo)) throw GitHubFailure.InvalidRequest
            return "/repos/$owner/$repo"
        }
    }
}

/** The names Code sends to GitHub or puts in a clone URL, checked first. iOS twin: GitHubNames in GitHubClient.swift. */
object GitHubNames {
    /** An account or organization: letters, digits and hyphens, 1 to 39, not starting or ending with a hyphen. */
    fun isOwner(name: String) = name.length in 1..39 && !name.startsWith("-") && !name.endsWith("-") &&
        name.all { it.isAsciiAlphanumeric() || it == '-' }

    /** A repository: letters, digits, `.`, `_` and `-`, 1 to 100, not `.` or `..`. */
    fun isRepo(name: String) = name.length in 1..100 && name != "." && name != ".." &&
        name.all { it.isAsciiAlphanumeric() || it in "._-" }

    /** A branch or ref as git allows it, and nothing that could change a URL or header. */
    fun isBranch(name: String): Boolean {
        if (name.length !in 1..255 || name.startsWith("-") || name.startsWith("/") || name.startsWith(".") || name.endsWith("/") ||
            name.endsWith(".") || name.endsWith(".lock") || ".." in name || "@{" in name || "//" in name || "/." in name) return false
        return name.all { it.code in 33..126 && it !in "~^:?*[\\" }
    }

    fun isEmail(text: String) = text.length <= 254 && text.all { it.code in 33..126 } && '@' in text

    fun isHeaderValue(text: String) = text.length <= 256 && text.all { it.code in 32..126 }

    /** One path segment: unreserved characters stay, everything else (`/` included) is percent-encoded. */
    fun encodeSegment(text: String) = encode(text, "-._~")

    fun encodeQuery(text: String) = encode(text, "-._~:")

    private fun encode(text: String, keeping: String) = buildString {
        for (byte in text.toByteArray()) {
            val char = (byte.toInt() and 0xFF).toChar()
            if (char.isAsciiAlphanumeric() || char in keeping) append(char) else append("%%%02X".format(byte.toInt() and 0xFF))
        }
    }

    private fun Char.isAsciiAlphanumeric() = this in '0'..'9' || this in 'a'..'z' || this in 'A'..'Z'
}

private fun JsonObject.primitive(name: String) = this[name] as? JsonPrimitive

private fun JsonObject.string(name: String): String? = primitive(name)?.takeIf { it.isString }?.content

private fun JsonObject.long(name: String): Long? = primitive(name)?.takeIf { !it.isString }?.longOrNull

private fun JsonObject.bool(name: String): Boolean? = primitive(name)?.takeIf { !it.isString }?.booleanOrNull

/** An https URL only. */
private fun JsonObject.httpsUrl(name: String): String? =
    string(name)?.takeIf { it.startsWith("https://") }?.toHttpUrlOrNull()?.toString()

