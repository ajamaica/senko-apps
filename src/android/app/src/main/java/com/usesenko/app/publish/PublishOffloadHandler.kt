package com.usesenko.app.publish

import android.content.Context
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.sandbox.GuestPaths
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.sandbox.offload.OffloadArgs
import com.usesenko.app.sandbox.offload.OffloadOutput
import com.usesenko.app.sandbox.offload.OffloadSession
import com.usesenko.app.ui.navigation.ShownChat
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject

internal class PublishResult(
    val exit: Int,
    val action: String,
    val data: JSONObject? = null,
    val error: PublishException? = null,
    val help: String? = null,
) {
    /** The native tools' usual envelope. */
    fun envelope(): JSONObject {
        val body = JSONObject().put("ok", error == null).put("tool", PublishCommand.NAME).put("action", action)
        return if (error == null) body.put("data", data ?: JSONObject())
        else body.put("error", JSONObject().put("code", error.code).put("message", error.message.orEmpty()))
    }
}

/**
 * `senko-publish`: argv in, result out. Contract and shared cases: src/shared/publish/README.md.
 * Nothing here touches Android, the network or the screen directly; that is all in [PublishEnvironment].
 */
internal object PublishCommand {
    const val NAME = "senko-publish"
    private val subcommands = setOf("deploy", "list", "status", "errors", "pause", "resume", "delete")
    private val appId = Regex("[A-Za-z0-9-]{1,64}")

    private class Arguments(
        val operands: List<String>, val name: String?, val app: String?, val deleteClasses: List<String>, val help: Boolean,
    )

    suspend fun run(argv: List<String>, environment: PublishEnvironment): PublishResult {
        var action = ""
        return try {
            val arguments = parse(argv)
            if (arguments.help) return PublishResult(0, "help", help = HELP)
            action = arguments.operands.firstOrNull()
                ?: throw PublishException.usage("Say what to do: deploy, list, status, errors, pause, resume or delete. See --help.")
            if (action !in subcommands) {
                val unknown = action
                action = ""
                throw PublishException.usage("Unknown command '$unknown'. Use deploy, list, status, errors, pause, resume or delete.")
            }
            val rest = arguments.operands.drop(1)
            if (action != "deploy" && (arguments.name != null || arguments.app != null || arguments.deleteClasses.isNotEmpty())) {
                throw PublishException.usage("--name, --app and --delete-class only go with deploy.")
            }
            val data = when (action) {
                "deploy" -> deploy(arguments, rest, environment)
                "list" -> { noOperands(rest, "list"); list(environment) }
                "status" -> status(one(rest, "status"), environment)
                "errors" -> JSONObject().put("errors", environment.backend.errors(resolve(one(rest, "errors"), environment)))
                "pause" -> one(rest, "pause").let { app -> PublishFlow.pause(environment) { resolve(app, environment) } }
                "resume" -> one(rest, "resume").let { app -> PublishFlow.resume(environment) { resolve(app, environment) } }
                else -> delete(one(rest, "delete"), environment)
            }
            PublishResult(0, action, data)
        } catch (e: PublishException) {
            PublishResult(e.exit, action, error = e)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            PublishResult(PublishException.EXIT_FAILED, action, error = PublishException.failed(message = "senko-publish failed unexpectedly (${e::class.java.simpleName})."))
        }
    }

    private fun parse(argv: List<String>): Arguments {
        val operands = ArrayList<String>()
        val deleteClasses = ArrayList<String>()
        var name: String? = null
        var app: String? = null
        var help = false
        var index = 0
        while (index < argv.size) {
            val token = argv[index++]
            val flag = token.substringBefore('=')
            fun value(): String = when {
                '=' in token -> token.substringAfter('=')
                index < argv.size -> argv[index++]
                else -> throw PublishException.usage("$flag needs a value.")
            }
            when {
                // Empty is a mistake to point out; a name that only cleans to nothing falls through.
                flag == "--name" -> name = value().ifEmpty { throw PublishException.usage("--name cannot be empty.") }
                flag == "--app" -> app = value().trim().ifEmpty { throw PublishException.usage("--app needs a value.") }
                flag == "--delete-class" -> deleteClasses.add(value())
                token == "--help" || token == "-h" -> help = true
                // How the output is printed; the handler reads these.
                token == "--compact" || token == "--quiet" || token == "-q" -> Unit
                token.startsWith("-") && token.length > 1 -> throw PublishException.usage("Unknown option $token. See --help.")
                else -> operands.add(token)
            }
        }
        return Arguments(operands, name, app, deleteClasses, help)
    }

    private fun one(rest: List<String>, action: String): String =
        rest.singleOrNull() ?: throw PublishException.usage("Usage: $NAME $action <app id or URL>")

    private fun noOperands(rest: List<String>, action: String) {
        if (rest.isNotEmpty()) throw PublishException.usage("Usage: $NAME $action")
    }

    internal fun guestFolder(argument: String, cwd: String): String? = PublishFlow.guestFolder(argument, cwd)

    private suspend fun deploy(arguments: Arguments, rest: List<String>, environment: PublishEnvironment): JSONObject {
        val argument = rest.singleOrNull()
            ?: throw PublishException.usage("Usage: $NAME deploy <folder> [--name NAME] [--app ID] [--delete-class NAME]...")
        val folder = guestFolder(argument, environment.cwd) ?: throw PublishException.usage(
            "$argument is not in this chat's files. Put the app in a folder under /var/senko/workspace.",
        )
        return PublishFlow.deploy(PublishFlow.Deploy(folder, arguments.name, arguments.app, arguments.deleteClasses), environment)
    }

    private fun app(app: JSONObject, environment: PublishEnvironment) = PublishFlow.app(app, environment)
    private suspend fun find(reference: String, environment: PublishEnvironment) = PublishFlow.find(reference, environment)
    private suspend fun delete(reference: String, environment: PublishEnvironment) = PublishFlow.delete(reference, environment)

    /** An id goes to the backend as it is; a URL is looked up in the account's list first. */
    private suspend fun resolve(reference: String, environment: PublishEnvironment): String =
        if (appId.matches(reference)) reference else find(reference, environment).optString("id")

    private suspend fun list(environment: PublishEnvironment): JSONObject {
        val account = environment.backend.list()
        return JSONObject().put("apps", JSONArray(account.apps.map { app(it, environment) }))
            .put("limit", account.limit).put("can_publish", account.canPublish)
    }

    private suspend fun status(reference: String, environment: PublishEnvironment): JSONObject =
        app(find(reference, environment), environment)

    val HELP = """
        senko-publish - Put an app folder on the web and manage published apps

        USAGE:
          senko-publish deploy <folder> [--name NAME] [--app ID] [--delete-class NAME]...
          senko-publish list
          senko-publish status <app>
          senko-publish errors <app>
          senko-publish pause <app>
          senko-publish resume <app>
          senko-publish delete <app>

        <folder> is a folder inside /var/senko/workspace, attachments or shared, or inside
        one mount, and has an index.html at its top level. <app> is an app id or its URL.

        The first deploy of a folder, deploy --app and delete show the person a sheet;
        only they can answer it. Exit 3 (needs_user) means nobody was in the chat to
        answer (updates need someone there too), exit 4 (cancelled) means they chose Cancel.

        DEPLOY OPTIONS:
          --name NAME           App name (default: "name" in senko.app.json, else the folder name)
          --app ID              Replace an app published from another folder or device
          --delete-class NAME   Confirm that a Durable Object class and its data are removed

        OUTPUT OPTIONS:
          --compact, -q

        LIMITS:
          At most 20 MB and 1,000 files; dot-files and links are left out. The folder must be one
          app's own folder, e.g. /var/senko/workspace/myapp, not workspace itself. Later deploys of
          the same folder update the same address without a sheet.

        SERVER PART (optional, for data kept on the server and shared between visitors):
          Add senko.app.json, e.g. {"name":"Guest book","durable_objects":["Book"]}, and one worker.js.
          worker.js is an ES module of at most 1 MB whose default export handles requests under
          /api/ (every other path serves the folder's files) and which exports every class listed
          in durable_objects. Each class extends DurableObject, is bound as env.<ClassName> (so
          none may be named ASSETS) and stores data with this.ctx.storage.sql:

            import { DurableObject } from "cloudflare:workers";
            export class Book extends DurableObject {
              constructor(ctx, env) { super(ctx, env); ctx.storage.sql.exec("CREATE TABLE IF NOT EXISTS notes (text TEXT)"); }
              add(text) { this.ctx.storage.sql.exec("INSERT INTO notes VALUES (?)", text); return this.ctx.storage.sql.exec("SELECT text FROM notes").toArray().map((row) => row.text); }
            }
            export default { async fetch(request, env) { return Response.json(await env.Book.get(env.Book.idFromName("main")).add(await request.text())); } };

          worker.js may contain the word `import` only as that single first line, nowhere else, not
          even in comments or strings. Server code cannot call other sites (a fetch() to the
          internet fails there); call other services from the page instead.
          Server code cannot run on this phone, so test it published: deploy, open the URL with
          browser_use, try the main action, read `senko-publish errors <app>`, fix and deploy again.
          Removing a published class needs --delete-class NAME and deletes its stored data, so ask
          the person first.
    """.trimIndent() + "\n"
}

/** Guest folder → its opened directory, through the mounts of the very process that ran the command. */
internal object PublishFolders {
    /**
     * [mounts] are guest target → host source for this command's own shell, so a chat can only ever
     * name its own workspace and the folders mounted into it. [openMount] opens a mount's source;
     * from there each part of the path is opened from the directory before it, so there is no
     * moment between checking a path and using it. Null when there is no such directory or any
     * part below the mount is a link: the guest could otherwise point a folder in its workspace at
     * memory or at another chat's files.
     */
    fun open(mounts: List<Pair<String, String>>, guestPath: String, openMount: (String) -> PublishDirectory?): PublishDirectory? {
        val (target, source) = mounts.filter { (target, _) -> guestPath.startsWith("$target/") }
            .maxByOrNull { it.first.length } ?: return null
        val parts = guestPath.removePrefix(target).split('/').filter { it.isNotEmpty() }
        if (parts.any { it == "." || it == ".." }) return null
        return try {
            var current = openMount(source) ?: return null
            for (part in parts) {
                val next = try { current.directory(part) } finally { current.close() }
                current = next ?: return null
            }
            current
        } catch (_: java.io.IOException) { null }
    }
}

/** Who is there to answer, for a command run in [session]. */
internal object PublishPresence {
    /**
     * True when the person has this very chat on screen. A run started by a scheduled task, a
     * suggestion, the assistant, a tile or a notification action carries no mark of its own, so
     * what is checked is where the person is: Senko's main window in front, unlocked, showing the
     * chat the command belongs to. The terminal (no chat) only needs Senko in front.
     */
    fun inChat(session: String?, someoneThere: Boolean, mainInFront: Boolean, shownChat: String?): Boolean =
        someoneThere && (session == null || (mainInFront && shownChat == session))
}

/** Registers as `senko-publish`. Runs on the offload IPC worker thread, so waiting for the sheet is fine. */
class PublishOffloadHandler(private val context: Context) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val argv = request.argv.drop(1)
        val args = OffloadArgs(argv)
        // Only the runtime's owner says which chat this is; the guest's own environment is not trusted.
        val session = (OffloadSession.originOf(request, context.filesDir) as? OffloadSession.Origin.Shell)?.sessionId
        val scope = request.runtime?.scope
        // A background check runs while nobody is in the chat, whatever is on screen.
        val unattended = scope == null || scope.backgroundCheck
        val mounts = scope?.mounts.orEmpty().map { it.target to it.source }
        val attended = {
            !unattended && PublishPresence.inChat(session, PublishConsent.someoneThere(), PublishConsent.mainInFront(), ShownChat.id.value)
        }
        val environment = PublishEnvironment(
            chat = session.orEmpty(),
            backend = PublishBackend.live(SenkoApiClient.get(context)),
            links = PublishedAppLinks.get(context),
            folder = { path -> PublishFolders.open(mounts, path, DescriptorPublishDirectory::open) },
            ask = { if (attended()) PublishConsent.ask(it, context) else PublishConsentAnswer.NEEDS_USER },
            attended = attended,
            cwd = request.cwd.ifEmpty { "/" },
            changed = { PublishedAppsHomeStore.get(context).appsChanged() },
        )
        val result = try {
            runBlocking { PublishCommand.run(argv, environment) }
        } catch (e: InterruptedException) {
            // The chat stopped the command; a sheet still up is closed by the cancelled wait.
            Thread.currentThread().interrupt()
            return NativeOffloadResult(130, "")
        }
        result.help?.let { return NativeOffloadResult(0, it) }
        result.error?.let { AppLogger.warning(TAG, "${result.action.ifEmpty { "-" }} failed: ${it.code}") }
        return NativeOffloadResult(result.exit, OffloadOutput.formatBody(result.envelope().toString(2), args) + "\n")
    }

    private companion object { const val TAG = "PublishOffload" }
}
