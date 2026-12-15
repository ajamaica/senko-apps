package com.usesenko.app.ui.settings

import android.content.Context
import android.content.SharedPreferences
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.data.repository.BackgroundSettingsRepository
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class BackgroundSettingsContractTest {
    private lateinit var context: Context
    private lateinit var prefs: SharedPreferences
    private lateinit var previous: Map<String, *>
    @Before fun isolate() {
        context = ApplicationProvider.getApplicationContext()
        prefs = context.getSharedPreferences("background_settings", Context.MODE_PRIVATE)
        previous = prefs.all.toMap()
        assertTrue(prefs.edit().clear().commit())
    }
    @After fun restore() {
        val editor = prefs.edit().clear()
        previous.forEach { (key, value) ->
            when (value) {
                is Boolean -> editor.putBoolean(key, value)
                is Int -> editor.putInt(key, value)
                is Long -> editor.putLong(key, value)
                is Float -> editor.putFloat(key, value)
                is String -> editor.putString(key, value)
                is Set<*> -> editor.putStringSet(key, value.filterIsInstance<String>().toSet())
            }
        }
        assertTrue(editor.commit())
        assertEquals(previous, prefs.all)
    }
    @Test fun defaultsSavedCompatibilityCoordinatesAndIndependentInstances() {
        val first = BackgroundSettingsRepository(context)
        assertTrue(first.taskNotificationsEnabled.value)
        assertFalse(first.backgroundOverlayEnabled.value)
        assertFalse(first.dynamicIslandEnabled.value)
        assertEquals(-1, first.getOverlayX()); assertEquals(-1, first.getOverlayY())
        prefs.edit().putBoolean("taskNotificationsEnabled", false)
            .putBoolean("backgroundOverlayEnabled", true).putBoolean("dynamicIslandEnabled", true)
            .putInt("backgroundOverlayX", 19).putInt("backgroundOverlayY", 42)
            .putBoolean("background_notifications_enabled", true).commit()
        assertTrue(first.taskNotificationsEnabled.value)
        assertFalse(first.backgroundOverlayEnabled.value)
        assertFalse(first.dynamicIslandEnabled.value)
        val restored = BackgroundSettingsRepository(context)
        assertFalse(restored.taskNotificationsEnabled.value)
        assertTrue(restored.backgroundOverlayEnabled.value)
        assertTrue(restored.dynamicIslandEnabled.value)
        restored.setBackgroundOverlayEnabled(false)
        assertEquals(19, restored.getOverlayX()); assertEquals(42, restored.getOverlayY())
        restored.setOverlayPosition(33, 55)
        assertEquals(33, first.getOverlayX()); assertEquals(55, first.getOverlayY())
        assertTrue(prefs.getBoolean("background_notifications_enabled", false))
    }
    @Test fun eachSetterPublishesAfterPreferencesAndDoesNotRefreshOtherInstance() = runBlocking {
        val changed = BackgroundSettingsRepository(context)
        val stale = BackgroundSettingsRepository(context)
        val observations = mutableListOf<Boolean>()
        val task = launch(kotlinx.coroutines.Dispatchers.Unconfined, start = CoroutineStart.UNDISPATCHED) {
            changed.taskNotificationsEnabled.drop(1).collect {
                observations += prefs.getBoolean("taskNotificationsEnabled", true) == it
            }
        }
        val overlay = launch(kotlinx.coroutines.Dispatchers.Unconfined, start = CoroutineStart.UNDISPATCHED) {
            changed.backgroundOverlayEnabled.drop(1).collect {
                observations += prefs.getBoolean("backgroundOverlayEnabled", false) == it
            }
        }
        val live = launch(kotlinx.coroutines.Dispatchers.Unconfined, start = CoroutineStart.UNDISPATCHED) {
            changed.dynamicIslandEnabled.drop(1).collect {
                observations += prefs.getBoolean("dynamicIslandEnabled", false) == it
            }
        }
        try {
            changed.setTaskNotificationsEnabled(false)
            changed.setBackgroundOverlayEnabled(true)
            changed.setDynamicIslandEnabled(true)
            kotlinx.coroutines.yield()
            assertEquals(listOf(true, true, true), observations)
            assertTrue(stale.taskNotificationsEnabled.value)
            assertFalse(stale.backgroundOverlayEnabled.value)
            assertFalse(stale.dynamicIslandEnabled.value)
        } finally {
            task.cancelAndJoin(); overlay.cancelAndJoin(); live.cancelAndJoin()
        }
    }
}
