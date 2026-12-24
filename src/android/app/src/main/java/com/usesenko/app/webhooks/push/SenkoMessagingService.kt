package com.usesenko.app.webhooks.push

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.webhooks.WebhookOpenedStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** Receives the server's data-only event pushes, in the foreground and the background alike. */
class SenkoMessagingService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val push = WebhookNotifier.parse(message.data) ?: return
        val account = SenkoApiClient.get(applicationContext).accountKey
        if (!WebhookNotifier.accepts(account, WebhookOpenedStore(applicationContext).pushToken)) return
        WebhookNotifier.post(applicationContext, push)
    }

    override fun onNewToken(token: String) {
        val context = applicationContext
        // Outlives the service, which may be destroyed as soon as this returns.
        work.launch { PushSetup.tokenChanged(context, token) }
    }

    private companion object {
        val work = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    }
}
