package com.usesenko.app.data.repository

import android.content.ContextWrapper
import android.content.SharedPreferences
import java.lang.reflect.Proxy
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test

/** A setter of the background settings writes its preference before it publishes the new value. */
class BackgroundSettingsOrderTest {
    private val stored = mutableMapOf<String, Any?>()

    private val prefs = Proxy.newProxyInstance(SharedPreferences::class.java.classLoader, arrayOf(SharedPreferences::class.java)) { _, method, args ->
        when (method.name) {
            "getBoolean", "getInt" -> stored[args!![0] as String] ?: args[1]
            "edit" -> editor()
            else -> null
        }
    } as SharedPreferences

    private fun editor(): SharedPreferences.Editor {
        val pending = mutableMapOf<String, Any?>()
        return Proxy.newProxyInstance(SharedPreferences.Editor::class.java.classLoader, arrayOf(SharedPreferences.Editor::class.java)) { proxy, method, args ->
            when (method.name) {
                "putBoolean", "putInt" -> { pending[args!![0] as String] = args[1]; proxy }
                "apply" -> { stored.putAll(pending); null }
                "commit" -> { stored.putAll(pending); true }
                else -> proxy
            }
        } as SharedPreferences.Editor
    }

    private val context = object : ContextWrapper(null) {
        override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = prefs
    }

    @Test fun eachSetterHasWrittenItsPreferenceWhenTheValueIsPublished() = runBlocking {
        val repository = BackgroundSettingsRepository(context)
        val seen = mutableListOf<Boolean>()
        fun watch(flow: kotlinx.coroutines.flow.StateFlow<Boolean>, key: String, default: Boolean) =
            launch(Dispatchers.Unconfined, start = CoroutineStart.UNDISPATCHED) {
                flow.drop(1).collect { seen += (stored[key] ?: default) == it }
            }
        val jobs = listOf(
            watch(repository.taskNotificationsEnabled, "taskNotificationsEnabled", true),
            watch(repository.backgroundOverlayEnabled, "backgroundOverlayEnabled", false),
            watch(repository.dynamicIslandEnabled, "dynamicIslandEnabled", false),
        )
        repository.setTaskNotificationsEnabled(false)
        repository.setBackgroundOverlayEnabled(true)
        repository.setDynamicIslandEnabled(true)
        jobs.forEach { it.cancelAndJoin() }
        assertEquals(listOf(true, true, true), seen)
    }
}
