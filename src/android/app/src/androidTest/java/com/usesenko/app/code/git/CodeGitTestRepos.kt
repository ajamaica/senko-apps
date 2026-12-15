package com.usesenko.app.code.git

import android.content.Context
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.core.CodeSession
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.senko.CodeCommitIdentity
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject

/**
 * Git repositories for the Git tab's device tests, made with no git program (there is none on the device): a folder
 * gets the few files a repository starts as and the engine commits into it. Every remote is a `file://` bare repository
 * under the engine's test remotes folder (debug builds only, asked for with CodeCoordinator.askTestRemotes): no test
 * reaches the network. iOS twin: Code/Git/CodeGitFixtures.swift.
 */
class CodeGitTestRepos(private val context: Context) {
    val coordinator = CodeCoordinator.shared(context)
    val store = CodeStore.application(context)
    val settings = CodeProjectSettingsStore.application(context)
    private val made = mutableListOf<CodeRecent>()
    /** This test's own folder inside the test remotes folder. */
    val remotes: File

    init {
        CodeCoordinator.askTestRemotes(context)
        // The configuration runs on the coordinator's worker: anything after it on that worker sees it.
        runBlocking { coordinator.recents() }
        val root = CodeCoordinator.engineFolders(context, testRemotes = true).second ?: error("debug builds only")
        remotes = File(root, "t-" + UUID.randomUUID().toString().take(8)).apply { mkdirs() }
    }

    /** A library project [name] holding [files], made a repository on `main` (nothing committed yet). */
    fun project(name: String, files: Map<String, String>): CodeRecent = runBlocking {
        val recent = coordinator.create(name + UUID.randomUUID().toString().take(6))
        made += recent
        val root = root(recent)
        initRepository(root, bare = false)
        for ((rel, text) in files) File(root, rel).apply { parentFile?.mkdirs(); writeText(text) }
        recent
    }

    fun root(recent: CodeRecent) = File(store.library, recent.title)

    /** A bare repository in this test's remotes folder, and its URL. */
    fun origin(name: String = "origin.git"): Pair<File, String> {
        val folder = File(remotes, name)
        initRepository(folder, bare = true)
        return folder to "file://" + folder.canonicalPath
    }

    /** [body] with the project's session (opened and released here). */
    fun <T> session(recent: CodeRecent, body: (CodeSession) -> T): T = runBlocking {
        val (session, _) = coordinator.open(recent.id)
        try { body(session) } finally { coordinator.close(recent.id) }
    }

    fun store(recent: CodeRecent, remotes: Map<String, String>, identity: CodeCommitIdentity? = AUTHOR) {
        settings.update(recent.id) { it.copy(remotes = remotes, commitIdentity = identity) }
    }

    fun cleanUp(): Unit = runBlocking {
        runCatching { coordinator.closeAll() }
        for (recent in made) {
            runCatching { coordinator.deleteProject(recent.id) }
            runCatching { coordinator.forget(recent.id) }
        }
        remotes.deleteRecursively()
        Unit
    }

    companion object {
        val AUTHOR = CodeCommitIdentity("Test Person", "test@example.com")

        /** A new repository at [folder] on `main`: `HEAD`, `config`, `objects/` and `refs/` in `.git`, or in [folder] when [bare]. */
        fun initRepository(folder: File, bare: Boolean) {
            val git = if (bare) folder else File(folder, ".git")
            for (sub in listOf("objects/info", "objects/pack", "refs/heads", "refs/tags")) File(git, sub).mkdirs()
            File(git, "HEAD").writeText("ref: refs/heads/main\n")
            File(git, "config").writeText("[core]\n\trepositoryformatversion = 0\n\tfilemode = true\n\tbare = $bare\n")
        }

        private fun json(build: kotlinx.serialization.json.JsonObjectBuilder.() -> Unit) = buildJsonObject(build).toString().toByteArray()

        fun stage(session: CodeSession, vararg paths: String) {
            for (path in paths) session.git(CodeNative.GIT_STAGE, json { put("path", path) })
        }

        fun commit(session: CodeSession, message: String, author: CodeCommitIdentity = AUTHOR): String {
            val out = session.git(CodeNative.GIT_COMMIT, json {
                put("message", message); putJsonObject("author") { put("name", author.name); put("email", author.email) }
            })
            return Json.parseToJsonElement(out.text()).jsonObject["oid"]!!.jsonPrimitive.content
        }

        fun push(session: CodeSession, url: String, expect: String, setUpstream: Boolean, branch: String = "main") =
            wait(session.gitJob(CodeNative.GIT_PUSH, json {
                put("url", url); put("remoteName", "origin"); put("branch", branch); put("expect", expect); put("setUpstream", setUpstream)
            }))

        fun pull(session: CodeSession, url: String) =
            wait(session.gitJob(CodeNative.GIT_PULL, json { put("url", url); put("remoteName", "origin"); put("mode", "ff"); put("branch", "main") }))

        /** Waits for a job's end on this thread; its result, or a failure (its code) thrown. */
        fun wait(job: Long): JsonObject {
            var seq = 0L
            while (true) {
                val text = CodeNative.run(CodeNative.JOB_WAIT, 0, 0, json { put("job", job); put("afterSeq", seq); put("timeoutMs", 1000) }).text()
                val update = Json.parseToJsonElement(text).jsonObject
                seq = update["seq"]?.jsonPrimitive?.long ?: seq
                if (update["state"]?.jsonPrimitive?.content != "done") continue
                val result = update["result"] as? JsonObject ?: JsonObject(emptyMap())
                if (update["status"]?.jsonPrimitive?.long != 0L) error("job failed: " + (result["failure"] as? JsonPrimitive)?.content)
                return result
            }
        }

    }
}
