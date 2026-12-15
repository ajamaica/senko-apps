package com.usesenko.app.offload

import android.content.ComponentName
import android.content.Context
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class SenkoNotificationListenerService : NotificationListenerService() {
    override fun onListenerConnected() { current = this }
    override fun onListenerDisconnected() { current = null }
    override fun onNotificationPosted(sbn: StatusBarNotification) {
        waiters.remove(key(sbn.packageName, sbn.id))?.forEach { it.countDown() }
    }
    override fun onNotificationRemoved(sbn: StatusBarNotification) = Unit

    companion object {
        @Volatile private var current: SenkoNotificationListenerService? = null
        private val waiters = ConcurrentHashMap<String, MutableList<CountDownLatch>>()
        const val SETTINGS_ACTION = Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS
        private fun key(pkg: String, id: Int) = "$pkg:$id"

        fun isConnected(): Boolean = current != null
        fun getActiveNotifications(): Array<StatusBarNotification>? = try { current?.activeNotifications } catch (_: SecurityException) { null }
        fun findActive(key: String): StatusBarNotification? = try { current?.getActiveNotifications(arrayOf(key))?.firstOrNull() } catch (_: SecurityException) { null }
        fun dismiss(key: String): Boolean {
            val service = current ?: return false
            service.cancelNotification(key)
            return true
        }
        fun isEnabled(context: Context): Boolean =
            Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners")
                ?.split(':')?.any { ComponentName.unflattenFromString(it)?.packageName == context.packageName } == true

        fun awaitPosted(pkg: String, id: Int, timeoutMs: Long = 2_000L): Boolean {
            if (getActiveNotifications()?.any { it.packageName == pkg && it.id == id } == true) return true
            if (!isConnected()) return false
            val token = key(pkg, id)
            val signal = CountDownLatch(1)
            waiters.compute(token) { _, active -> (active ?: mutableListOf()).apply { add(signal) } }
            return try {
                if (getActiveNotifications()?.any { it.packageName == pkg && it.id == id } == true) signal.countDown()
                signal.await(timeoutMs, TimeUnit.MILLISECONDS)
            }
            catch (_: InterruptedException) { Thread.currentThread().interrupt(); false }
            finally { waiters.computeIfPresent(token) { _, active -> active.remove(signal); active.takeIf { it.isNotEmpty() } } }
        }
    }
}
