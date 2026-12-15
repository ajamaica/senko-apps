package com.usesenko.app.sandbox

import android.util.Log
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/** Registry storage is separate from the runtime's worker lifecycle. */
private class NativeHandlerCatalog {
    private val entries = ConcurrentHashMap<String, NativeOffloadHandler>()

    operator fun get(name: String): NativeOffloadHandler? = entries[name]
    fun containsKey(name: String): Boolean = entries.containsKey(name)
    fun snapshot(): Set<String> = entries.keys.toSet()

    fun install(name: String, handler: NativeOffloadHandler) {
        require(name.isNotEmpty())
        entries.put(name, handler)
        Log.d("NativeOffloadServer", "register '$name' (total=${entries.size})")
    }
}

object NativeOffloadServer {
    private val handlers = NativeHandlerCatalog()

    val registeredHandlers: Set<String> get() = handlers.snapshot()

    fun register(name: String, handler: NativeOffloadHandler) {
        handlers.install(name, handler)
    }

    fun isRegistered(name: String): Boolean = handlers.containsKey(name)

    /** Chat card actions use the same filesystem and trusted identity as guest commands. */
    suspend fun dispatchInProcess(context: android.content.Context, argv: List<String>, sessionId: String): NativeOffloadResult {
        val name = argv.firstOrNull().orEmpty()
        if (!handlers.containsKey(name)) return NativeOffloadResult(127, "Native handler unavailable: $name")
        fun quote(value: String) = "'" + value.replace("'", "'\"'\"'") + "'"
        val command = "exec " + (listOf("/usr/local/bin/$name") + argv.drop(1)).joinToString(" ", transform = ::quote)
        val result = ShellExecutor.execute(context, command, sessionId = sessionId)
        return NativeOffloadResult(result.exitCode, result.output)
    }

    /** Direct native dispatch for the shared runtime; identity is supplied by its owner. */
    fun runtimeHandler(scope: () -> RustOffloadScope): RustRuntimeHandler = RustRuntimeHandler { native, job ->
        job.checkActive()
        val context = RustOffloadContext(scope(), job)
        val request = context.request(native)
        val handler = handlers[native.handler]
        val sessionId = request.sessionId
        // A Code project's conversation calls no host tool outside its allowlist, whichever tool and however it was
        // started (typed, a script, npm test): the tools reach other chats, schedules and the person's data. A call with
        // no session id still passes: it comes from a process started for no chat (runtime setup, the home archive, the
        // terminal outside a chat), which needs these tools, and can't come from a confined session, which has no native
        // commands at all (RustRuntimeKernel.createProcess).
        if (sessionId != null && native.handler !in CodeShellHostTools.ALLOWED && ExecutionCoordinator.ownsShellBlocking(sessionId)) {
            // Marked owned: known to be Code. Not marked: the store failed (fail closed), so the words don't name Code.
            job.stderr.write(CodeShellHostTools.refusalFor(native.handler, known = ShellScopeRegistry.isOwned(sessionId)).toByteArray())
            CodeShellHostTools.EXIT
        } else if (handler == null) {
            job.stderr.write(("Native handler unavailable: ${native.handler}\n").toByteArray())
            127
        } else {
            if (context.scope.backgroundCheck &&
                com.usesenko.app.sandbox.offload.OffloadGate.backgroundRefusal(native.handler, request.argv) != null) {
                job.stderr.write(("Background check cannot use ${native.handler} without Allow permission.\n").toByteArray())
                126
            } else {
                val worker = Worker(Thread.currentThread())
                val accepted = cancellationSequence.get()
                synchronized(workerLock) {
                    request.sessionId?.let { id ->
                        if ((lastCancellation[id] ?: 0) > accepted) throw InterruptedException("Task stopped")
                        workers.getOrPut(id) { mutableSetOf() }.add(worker)
                    }
                }
                try {
                    job.checkActive()
                    val result = handler.handle(request)
                    job.checkActive()
                    job.stdout.write(result.output.toByteArray(Charsets.UTF_8))
                    result.exitCode
                } finally {
                    synchronized(workerLock) {
                        request.sessionId?.let { id ->
                            workers[id]?.remove(worker)
                            if (workers[id]?.isEmpty() == true) workers.remove(id)
                        }
                    }
                }
            }
        }
    }

    private data class Worker(val thread: Thread)

    private val workerLock = Any()

    private val workers = mutableMapOf<String, MutableSet<Worker>>()

    private val cancellationSequence = AtomicLong(0)

    private val lastCancellation = mutableMapOf<String, Long>()

    /** Interrupt waits/runBlocking handlers and disconnect their shell response. */
    fun cancelSession(sessionId: String) {
        val active = synchronized(workerLock) {
            lastCancellation[sessionId] = cancellationSequence.incrementAndGet()
            workers.remove(sessionId)?.toList().orEmpty()
        }
        active.forEach {
            it.thread.interrupt()
        }
    }
}
