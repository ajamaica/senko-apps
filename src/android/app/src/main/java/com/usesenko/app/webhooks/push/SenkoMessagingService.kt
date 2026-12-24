package com.usesenko.app.webhooks.push

import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** Receives the server's data-only event pushes, in the foreground and the background alike. */
class SenkoMessagingService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        WebhookNotifier.parse(message.data)?.let { WebhookNotifier.post(applicationContext, it) }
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
