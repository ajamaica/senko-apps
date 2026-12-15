package com.usesenko.app.publish

import com.usesenko.app.sandbox.GuestPaths
import org.json.JSONArray
import org.json.JSONObject

/** Everything `senko-publish` needs from outside, so the shared cases run with no device. */
internal class PublishEnvironment(
    /** The chat the command runs in; empty for the terminal. */
    val chat: String,
    val backend: PublishBackend,
    val links: PublishedAppLinks,
    /** A guest folder, opened; null when there is none or a link stands anywhere on its path. The command closes it. */
    val folder: (guestPath: String) -> PublishDirectory?,
    val ask: suspend (PublishConsentRequest) -> PublishConsentAnswer,
    /**
     * Whether the person is in this chat right now. Asked before anything that changes what is on
     * the web, sheet or no sheet: an agent running on its own must not be able to change a public address.
     */
    val attended: () -> Boolean = { true },
    val cwd: String = "/",
    val inFlight: PublishInFlight = PublishInFlight.shared,
    /**
     * Called after the backend accepted a publish, an update, a pause, a resume or a delete: the
     * owner's list of apps is no longer what it was. Home's "On the web" refreshes on it.
     */
    val changed: () -> Unit = {},
)

/** Which chat folders have a deploy running. A second one for the same folder is turned away, not queued. */
internal class PublishInFlight {
    private val running = HashSet<String>()

    suspend fun <T> only(key: String, block: suspend () -> T): T {
        // Two deploys of one folder at once would both find no app for it and make two; and a call
        // queued behind a sheet would publish, or ask again, long after the agent moved on.
        if (!synchronized(running) { running.add(key) }) {
            throw PublishException("deploy_in_progress", "This folder is already being published. Wait for that to finish.", PublishException.EXIT_BUSY)
        }
        try { return block() } finally { synchronized(running) { running.remove(key) } }
    }

    companion object { val shared = PublishInFlight() }
}

/**
 * What publishing does, whoever asks for it: the `senko-publish` command for the agent, and the
 * preview menu and the Published apps list for the person. One flow, so the rules about the
 * sheet, the folder records and a first deploy nobody heard back from cannot drift apart.
 * Contract: src/shared/publish/README.md.
 */
internal object PublishFlow {
    /** [folder] is a guest path that already passed [guestFolder]. */
    class Deploy(val folder: String, val name: String? = null, val app: String? = null, val deleteClasses: List<String> = emptyList())

    /**
     * The guest folder an argument names, when it is a folder of the chat's files that is narrow
     * enough to be one app: below workspace, attachments or shared, or below one mount. The roots
     * themselves, a whole mount and anything with `..` are refused.
     */
    fun guestFolder(argument: String, cwd: String): String? {
        val absolute = if (argument.startsWith("/")) argument else "$cwd/$argument"
        val parts = absolute.split('/').filter { it.isNotEmpty() && it != "." }
        if (parts.any { it == ".." }) return null
        val path = GuestPaths.normalize("/" + parts.joinToString("/"))
        if (!path.startsWith("${GuestPaths.ROOT}/")) return null
        val below = path.removePrefix("${GuestPaths.ROOT}/").split('/')
        val deepEnough = when (below[0]) {
            "workspace", "attachments", "shared" -> below.size >= 2
            "mounts" -> below.size >= 3
            else -> false
        }
        return path.takeIf { deepEnough }
    }

    suspend fun deploy(request: Deploy, environment: PublishEnvironment): JSONObject =
        environment.inFlight.only("${environment.chat}\n${request.folder}") {
            val root = environment.folder(request.folder) ?: throw PublishException.usage("No such folder: ${request.folder}")
            root.use { deployFolder(request, it, environment) }
        }

    private suspend fun deployFolder(wanted: Deploy, root: PublishDirectory, environment: PublishEnvironment): JSONObject {
        val folder = wanted.folder
        // Packed before asking: what goes out is exactly what the sheet described.
        val packed = PublishPacker.pack(root, fallbackName = folder.substringAfterLast('/'), name = wanted.name)
        val name = packed.name
        val chat = environment.chat
        if (!environment.attended()) throw PublishException.needsUser()
        fun done(reply: JSONObject, created: Boolean): JSONObject {
            val id = reply.optString("id")
            if (id.isNotEmpty()) environment.links.set(id, chat, folder, url(reply))
            environment.links.clearPending(chat, folder)
            environment.changed()
            return JSONObject().put("id", reply.opt("id") ?: JSONObject.NULL).put("url", reply.opt("url") ?: JSONObject.NULL)
                .put("status", reply.opt("status") ?: JSONObject.NULL)
                .put("files", packed.files.size).put("bytes", packed.bytes)
                .put("skipped", JSONArray(packed.skipped)).put("created", created)
        }

        var account: PublishList? = null
        val linked = if (wanted.app == null) environment.links.appId(chat, folder) else null
        if (linked != null) {
            try {
                return done(environment.backend.deploy(linked, name, wanted.deleteClasses, packed.files), created = false)
            } catch (e: PublishException) {
                if (e.code != "not_found") throw e
                // "Not found" is also what every route answers while publishing is switched off. Only
                // a list that works and does not have the app proves it was deleted somewhere else;
                // then the folder starts over as a new app, with the sheet.
                val fetched = environment.backend.list()
                if (fetched.apps.any { it.optString("id") == linked }) throw e
                environment.links.forget(linked)
                account = fetched
            }
        }

        val listed = account ?: environment.backend.list()
        if (!listed.canPublish) throw PublishException.notAllowed("subscription_required", "Subscribe to Senko to publish apps.")
        val target = wanted.app?.let { listed.find(it) ?: throw PublishException.notAllowed("not_found", "No such app.") }
        // An earlier first deploy of this folder went out and was never answered. If it did make an
        // app, that app has the name it was sent with, no folder here points at it yet, and it was
        // not there before the attempt. The name alone proves nothing: taking an older app of the
        // same name for it would overwrite something the person published on purpose.
        val unheard = if (target != null) null else environment.links.pending(chat, folder)?.let { note ->
            val taken = environment.links.linkedApps()
            listed.apps.filter { it.optString("name") == note.name && it.optString("id") !in taken && it.optString("id") !in note.known }
                .maxByOrNull { it.optString("updated_at") }
        }
        val existing = target ?: unheard
        val existingId = existing?.optString("id")
        // Whatever already has an address is being replaced, and the sheet says so by naming it.
        val replaced = existing?.let(::url)
        val request = PublishConsentRequest(
            kind = if (target != null || replaced != null) PublishConsentRequest.Kind.REPLACE else PublishConsentRequest.Kind.PUBLISH,
            name = name, folder = folder, url = replaced, files = packed.files.size, bytes = packed.bytes,
            showsTerms = !listed.termsAccepted,
            key = "deploy\n$chat\n$folder\n${existingId.orEmpty()}",
        )
        consent(request, environment)
        if (request.showsTerms) environment.backend.acceptTerms()
        if (existingId == null) environment.links.notePending(name, chat, folder, known = listed.apps.map { it.optString("id") })
        try {
            return done(environment.backend.deploy(existingId, name, wanted.deleteClasses, packed.files), created = existing == null)
        } catch (e: PublishException) {
            // Only a refusal (4xx) of a deploy that was creating the app settles it: the backend kept
            // nothing. After silence or a failure of ours the app may exist, and while catching up
            // with a pending app the note is what stops the next try from making a second one.
            if (existingId == null && e.status in 400..499) environment.links.clearPending(chat, folder)
            throw e
        }
    }

    /**
     * Pause and resume show no sheet, but each changes what the public sees, so each needs someone
     * there, checked before the backend hears anything. [resolve] turns what was typed into an id.
     */
    suspend fun pause(environment: PublishEnvironment, resolve: suspend () -> String): JSONObject {
        if (!environment.attended()) throw PublishException.needsUser()
        return app(environment.backend.pause(resolve()), environment).also { environment.changed() }
    }

    suspend fun resume(environment: PublishEnvironment, resolve: suspend () -> String): JSONObject {
        if (!environment.attended()) throw PublishException.needsUser()
        return app(environment.backend.resume(resolve()), environment).also { environment.changed() }
    }

    suspend fun delete(reference: String, environment: PublishEnvironment): JSONObject {
        if (!environment.attended()) throw PublishException.needsUser()
        val app = find(reference, environment)
        val id = app.optString("id")
        consent(PublishConsentRequest(
            kind = PublishConsentRequest.Kind.DELETE, name = PublishPacker.cleanName(app.optString("name")) ?: "App",
            folder = environment.links.folder(id, environment.chat), url = url(app),
            files = 0, bytes = 0, showsTerms = false, key = "delete\n$id",
        ), environment)
        environment.backend.delete(id)
        environment.links.forget(id)
        environment.changed()
        return JSONObject().put("deleted", true)
    }

    private suspend fun consent(request: PublishConsentRequest, environment: PublishEnvironment) {
        when (environment.ask(request)) {
            PublishConsentAnswer.ACCEPTED -> Unit
            PublishConsentAnswer.CANCELLED -> throw PublishException.cancelled()
            PublishConsentAnswer.NEEDS_USER -> throw PublishException.needsUser()
            PublishConsentAnswer.NEEDS_SCREEN_LOCK -> throw PublishException(
                "needs_user",
                "Set a screen lock to publish while Shizuku is allowed: this device has none, so Senko cannot tell the person's tap from one the agent made. Tell the person to set one in Android Settings.",
                PublishException.EXIT_NEEDS_USER,
            )
        }
    }

    suspend fun find(reference: String, environment: PublishEnvironment): JSONObject =
        environment.backend.list().find(reference) ?: throw PublishException.notAllowed("not_found", "No such app.")

    fun url(app: JSONObject): String? = if (app.isNull("url")) null else app.optString("url")

    /** The app as the contract prints it, with the folder this chat published it from. */
    fun app(app: JSONObject, environment: PublishEnvironment): JSONObject {
        val shaped = JSONObject()
        for (key in listOf("id", "name", "url", "status", "paused_reason", "updated_at")) shaped.put(key, app.opt(key) ?: JSONObject.NULL)
        return shaped.put("folder", environment.links.folder(app.optString("id"), environment.chat) ?: JSONObject.NULL)
    }
}
