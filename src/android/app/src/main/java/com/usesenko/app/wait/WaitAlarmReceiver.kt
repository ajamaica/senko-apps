package com.usesenko.app.wait

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.usesenko.app.logging.AppLogger
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** Fires one wait. Hands off to an app-scoped coroutine and returns quickly (GH#197: never block here). */
class WaitAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != WaitScheduler.ACTION_FIRE) return
        val id = intent.getStringExtra(WaitScheduler.EXTRA_ID) ?: return
        val app = context.applicationContext
        scope.launch {
            try { WaitScheduler.fire(app, id) } catch (t: Throwable) { AppLogger.error("WaitAlarmReceiver", "fire $id failed: ${t.message}") }
        }
    }

    private companion object {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    }
}
