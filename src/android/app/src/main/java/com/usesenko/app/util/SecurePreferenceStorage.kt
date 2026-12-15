package com.usesenko.app.util

import android.content.Context
import android.content.SharedPreferences
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.widget.Toast
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import java.util.Collections
import java.util.WeakHashMap
import java.util.concurrent.CancellationException

object EncryptedPrefsFactory {
    private const val TAG = "EncryptedPrefsFactory"
    private val sessions = mutableMapOf<Pair<String, String>, SessionPreferences>()

    fun safeCreate(context: Context, name: String): SharedPreferences {
        require('/' !in name && '\u0000' !in name) { "Preference name must be a filename" }
        val identity = context.dataDir.absolutePath to name
        return synchronized(sessions) {
            sessions[identity]?.let { return@synchronized it }
            repeat(2) {
                try {
                    val master = MasterKey.Builder(context, MasterKey.DEFAULT_MASTER_KEY_ALIAS)
                        .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
                        .build()
                    return@synchronized EncryptedSharedPreferences.create(
                        context,
                        name,
                        master,
                        EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                        EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
                    )
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    // A failed open does not establish that data or its shared key is disposable.
                }
            }
            val temporary = SessionPreferences()
            sessions[identity] = temporary
            Log.e(TAG, "Secure preferences unavailable; using temporary memory storage")
            val application = context.applicationContext ?: context
            Handler(Looper.getMainLooper()).post {
                // style: exception (System alerts, menus and lists: a toast with no screen; secure storage fails while opening, before or outside any Senko screen)
                Toast.makeText(
                    application,
                    "Secure storage is unavailable. Saved credentials cannot be loaded. " +
                        "Changes last only until the app closes.",
                    Toast.LENGTH_LONG,
                ).show()
            }
            temporary
        }
    }

    /** No disk access. A failed durable commit still updates memory, as SharedPreferences does. */
    private class SessionPreferences : SharedPreferences {
        private val lock = Any()
        private val values = mutableMapOf<String?, Any>()
        private val listeners = Collections.newSetFromMap(
            WeakHashMap<SharedPreferences.OnSharedPreferenceChangeListener, Boolean>(),
        )

        private fun copy(value: Any): Any = if (value is Set<*>) HashSet(value) else value

        override fun getAll(): MutableMap<String?, *> = synchronized(lock) {
            values.mapValuesTo(mutableMapOf()) { copy(it.value) }
        }

        override fun contains(key: String?): Boolean = synchronized(lock) { values.containsKey(key) }
        override fun getString(key: String?, defValue: String?): String? = synchronized(lock) {
            values[key]?.let { it as String } ?: defValue
        }

        @Suppress("UNCHECKED_CAST")
        override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? =
            synchronized(lock) {
                val stored = values[key] ?: return@synchronized defValues?.toMutableSet()
                (stored as Set<String>).toMutableSet()
            }

        override fun getInt(key: String?, defValue: Int): Int = synchronized(lock) {
            values[key]?.let { it as Int } ?: defValue
        }
        override fun getLong(key: String?, defValue: Long): Long = synchronized(lock) {
            values[key]?.let { it as Long } ?: defValue
        }
        override fun getFloat(key: String?, defValue: Float): Float = synchronized(lock) {
            values[key]?.let { it as Float } ?: defValue
        }
        override fun getBoolean(key: String?, defValue: Boolean): Boolean = synchronized(lock) {
            values[key]?.let { it as Boolean } ?: defValue
        }

        override fun registerOnSharedPreferenceChangeListener(
            listener: SharedPreferences.OnSharedPreferenceChangeListener,
        ) { synchronized(lock) { listeners.add(listener) } }

        override fun unregisterOnSharedPreferenceChangeListener(
            listener: SharedPreferences.OnSharedPreferenceChangeListener,
        ) { synchronized(lock) { listeners.remove(listener) } }

        override fun edit(): SharedPreferences.Editor = SessionEditor()

        private inner class SessionEditor : SharedPreferences.Editor {
            private val pending = mutableMapOf<String?, Any?>()
            private var clearPending = false

            private fun put(key: String?, value: Any?): SharedPreferences.Editor = apply {
                synchronized(this) { pending[key] = value?.let(::copy) }
            }

            override fun putString(key: String?, value: String?): SharedPreferences.Editor = put(key, value)
            override fun putStringSet(key: String?, values: MutableSet<String>?): SharedPreferences.Editor = put(key, values)
            override fun putInt(key: String?, value: Int): SharedPreferences.Editor = put(key, value)
            override fun putLong(key: String?, value: Long): SharedPreferences.Editor = put(key, value)
            override fun putFloat(key: String?, value: Float): SharedPreferences.Editor = put(key, value)
            override fun putBoolean(key: String?, value: Boolean): SharedPreferences.Editor = put(key, value)
            override fun remove(key: String?): SharedPreferences.Editor = put(key, null)
            override fun clear(): SharedPreferences.Editor = apply {
                synchronized(this) { clearPending = true }
            }

            override fun commit(): Boolean {
                apply()
                return false
            }

            override fun apply() {
                val (erase, updates) = synchronized(this) {
                    val transaction = clearPending to pending.toMap()
                    clearPending = false
                    pending.clear()
                    transaction
                }
                val changed = linkedSetOf<String?>()
                val observers = synchronized(lock) {
                    if (erase) {
                        changed.addAll(values.keys)
                        values.clear()
                    }
                    updates.forEach { (key, value) ->
                        if (value == null) {
                            if (values.remove(key) != null) changed.add(key)
                        } else if (values[key] != value) {
                            values[key] = value
                            changed.add(key)
                        }
                    }
                    listeners.toList()
                }
                if (changed.isEmpty() || observers.isEmpty()) return
                val notify = Runnable {
                    changed.forEach { key ->
                        observers.forEach { it.onSharedPreferenceChanged(this@SessionPreferences, key) }
                    }
                }
                if (Looper.myLooper() == Looper.getMainLooper()) notify.run()
                else Handler(Looper.getMainLooper()).post(notify)
            }
        }
    }
}
