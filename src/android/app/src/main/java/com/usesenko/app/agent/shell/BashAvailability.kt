package com.usesenko.app.agent.shell

import android.content.Context
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL

object OnDemandBash {
    fun interface Executor {
        suspend fun run(command: String, timeoutMs: Long): Int
    }

    sealed class Outcome {
        object Available : Outcome()
        data class Unavailable(val reason: String) : Outcome()
    }

    private val operation = Mutex()
    private var knownAvailability: Boolean? = null
    private var attempted = false

    suspend fun markDisappeared() = operation.withLock {
        knownAvailability = null
    }

    /**
     * [mayInstall] false (a Code project's shell, which can't write system folders): only look for bash. Never installs,
     * never counts a failure and never records "missing", so a Code shell can't use up the app's install attempts.
     */
    suspend fun ensureBash(context: Context, executor: Executor, mayInstall: Boolean = true): Outcome = operation.withLock {
        if (!mayInstall) {
            if (knownAvailability == true || probe(executor)) return@withLock Outcome.Available
            // l10n-ok: model-only text.
            return@withLock Outcome.Unavailable("bash isn't installed, and a Code project's shell can't install system packages")
        }
        knownAvailability?.let { found ->
            return@withLock if (found) Outcome.Available else Outcome.Unavailable("bash not installed")
        }
        if (probe(executor)) {
            knownAvailability = true
            return@withLock Outcome.Available
        }
        if (attempted) return@withLock unavailable("bash install already attempted this session")

        val history = context.getSharedPreferences("bash_install", Context.MODE_PRIVATE)
        if (history.getInt("failCount", 0) >= 3) {
            return@withLock unavailable("bash install disabled after 3 failures (retry manually: apk add bash)")
        }
        if (System.currentTimeMillis() - history.getLong("lastFailAt", 0L) < 86_400_000L) {
            return@withLock unavailable("bash install backing off (recent failure)")
        }

        attempted = true
        if (!mirrorReachable()) {
            recordFailure(context)
            return@withLock unavailable("network/apk mirror unreachable")
        }
        val installed = executor.run("apk add bash", 60_000L)
        if (installed == 0 && probe(executor)) {
            context.getSharedPreferences("bash_install", Context.MODE_PRIVATE).edit()
                .remove("failCount").remove("lastFailAt").apply()
            attempted = false
            knownAvailability = true
            Outcome.Available
        } else {
            recordFailure(context)
            unavailable("apk add bash failed (rc=$installed)")
        }
    }

    private suspend fun probe(executor: Executor): Boolean =
        executor.run("command -v bash >/dev/null 2>&1", 15_000L) == 0

    private fun unavailable(reason: String): Outcome.Unavailable {
        knownAvailability = false
        return Outcome.Unavailable(reason)
    }

    private fun recordFailure(context: Context) {
        val history = context.getSharedPreferences("bash_install", Context.MODE_PRIVATE)
        val failures = history.getInt("failCount", 0)
        history.edit().putInt("failCount", failures + 1)
            .putLong("lastFailAt", System.currentTimeMillis()).apply()
    }

    private suspend fun mirrorReachable(): Boolean = withContext(Dispatchers.IO) {
        try {
            val connection = URL("https://dl-cdn.alpinelinux.org/alpine/").openConnection() as HttpURLConnection
            try {
                connection.requestMethod = "HEAD"
                connection.connectTimeout = 5_000
                connection.readTimeout = 5_000
                connection.responseCode in 200..499
            } finally {
                connection.disconnect()
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            false
        }
    }
}
