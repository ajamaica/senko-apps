package com.usesenko.app.webhooks.push

import android.content.Context
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import com.usesenko.app.BuildConfig
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.webhooks.WebhookBackend
import com.usesenko.app.webhooks.WebhookOpenedStore
import com.usesenko.app.webhooks.WebhookResult
import com.usesenko.app.webhooks.WebhookTaskStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * Event pushes through Firebase, set up by hand. A build without the Firebase values never
 * touches the library, and nothing here ever throws to its caller.
 */
object PushSetup {
    data class Config(val projectId: String, val appId: String, val apiKey: String, val senderId: String)

    /** Null when any value is blank. */
    fun config(projectId: String, appId: String, apiKey: String, senderId: String): Config? =
        if (listOf(projectId, appId, apiKey, senderId).any { it.isBlank() }) null
        else Config(projectId, appId, apiKey, senderId)

    @Volatile var available = false
        private set

    private val mutex = Mutex()

    fun start(context: Context) {
        val config = config(
            BuildConfig.FCM_PROJECT_ID, BuildConfig.FCM_APP_ID,
            BuildConfig.FCM_API_KEY, BuildConfig.FCM_SENDER_ID,
        ) ?: return
        runCatching {
            FirebaseApp.initializeApp(
                context.applicationContext,
                FirebaseOptions.Builder()
                    .setProjectId(config.projectId)
                    .setApplicationId(config.appId)
                    .setApiKey(config.apiKey)
                    .setGcmSenderId(config.senderId)
                    .build(),
            )
            available = true
        }.onFailure { warn("start", it) }
    }

    /** Uploads this device's token, if there is a webhook task to push for and the server lacks it. */
    suspend fun sync(context: Context) {
        if (!available) return
        quietly("sync") {
            if (wanted(context)) upload(context, currentToken())
        }
    }

    suspend fun tokenChanged(context: Context, token: String) {
        if (!available) return
        quietly("token change") {
            if (wanted(context)) upload(context, token)
        }
    }

    private fun wanted(context: Context) =
        WebhookTaskStore(context).all().isNotEmpty() && SenkoApiClient.get(context).accountKey != null

    private suspend fun upload(context: Context, token: String) = mutex.withLock {
        uploadIfNew(WebhookOpenedStore(context), { SenkoApiClient.get(context).accountKey }, token) {
            WebhookBackend.live(context).registerDevice(it) is WebhookResult.Ok
        }
    }

    private suspend fun currentToken(): String = suspendCancellableCoroutine { continuation ->
        FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
            if (task.isSuccessful) continuation.resume(task.result)
            else continuation.resumeWithException(task.exception ?: IllegalStateException("No push token"))
        }
    }

    private suspend fun quietly(what: String, work: suspend () -> Unit) {
        try { work() }
        catch (cancelled: CancellationException) { throw cancelled }
        catch (error: Exception) { warn(what, error) }
    }

    private fun warn(what: String, error: Throwable) =
        AppLogger.warning("PushSetup", "Push $what failed: ${error.javaClass.simpleName}")
}

/**
 * Sends [token] unless it was already sent for the session [account] names. The token is kept
 * before the call, so a sign-out meanwhile can take it off; the session only after success.
 */
internal suspend fun uploadIfNew(
    store: WebhookOpenedStore, account: () -> String?, token: String, upload: suspend (String) -> Boolean,
) {
    val owner = account() ?: return
    if (store.pushToken == token && store.pushAccount == owner) return
    store.pushAccount = null
    store.pushToken = token
    if (upload(token) && account() == owner) store.pushAccount = owner
}
