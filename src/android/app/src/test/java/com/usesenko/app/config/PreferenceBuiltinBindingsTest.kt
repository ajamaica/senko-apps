package com.usesenko.app.config

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import com.usesenko.app.ui.settings.*
import java.lang.reflect.Proxy
import org.junit.Assert.*
import org.junit.Test

/** Verify public setting writes against the preference store read by the UI. */
class PreferenceBuiltinBindingsTest {
    private class Preferences {
        val values = linkedMapOf<String, Any?>()
        private val editor: SharedPreferences.Editor = Proxy.newProxyInstance(
            SharedPreferences.Editor::class.java.classLoader, arrayOf(SharedPreferences.Editor::class.java),
        ) { proxy, method, args ->
            when {
                method.name.startsWith("put") -> { values[args[0] as String] = args[1]; proxy }
                method.name == "remove" -> { values.remove(args[0] as String); proxy }
                method.name == "clear" -> { values.clear(); proxy }
                method.name == "apply" -> null
                method.name == "commit" -> true
                else -> error("Unexpected editor call: ${method.name}")
            }
        } as SharedPreferences.Editor
        val handle: SharedPreferences = Proxy.newProxyInstance(
            SharedPreferences::class.java.classLoader, arrayOf(SharedPreferences::class.java),
        ) { _, method, args ->
            when {
                method.name == "edit" -> editor
                method.name == "contains" -> values.containsKey(args[0])
                method.name == "getAll" -> values.toMap()
                method.name.startsWith("get") -> values[args[0]] ?: args[1]
                else -> error("Unexpected preference call: ${method.name}")
            }
        } as SharedPreferences
    }
    private class TestContext : ContextWrapper(null) {
        val stores = linkedMapOf<String, Preferences>()
        override fun getApplicationContext(): Context = this
        override fun getSharedPreferences(name: String, mode: Int): SharedPreferences =
            stores.getOrPut(name) { Preferences() }.handle
    }
    private fun fixture(): Pair<ConfigRegistry, TestContext> {
        val registry = ConfigRegistry::class.java.getDeclaredConstructor().apply { isAccessible = true }.newInstance()
        val context = TestContext()
        registerPreferenceBuiltins(registry, context)
        return registry to context
    }
    private fun ConfigRegistry.write(path: String, value: ConfigValue) = checkNotNull(resolveField(path)).write(value)

    @Test fun returnKeyUpdatesTheComposerReader() {
        val (registry, context) = fixture()
        registry.write("chat.returnKey", ConfigValue.Str("send"))
        assertTrue(returnKeySendsMessage(context))
        registry.write("chat.returnKey", ConfigValue.Str("newline"))
        assertFalse(returnKeySendsMessage(context))
    }

    @Test fun awakeAndPreviewUseTheUiStore() {
        val (registry, context) = fixture()
        registry.write("chat.keepScreenAwake", ConfigValue.Bool(true))
        registry.write("chat.toolPreview", ConfigValue.Bool(false))
        assertTrue(keepScreenAwakeEnabled(context))
        assertFalse(getAppearancePrefs(context).getBoolean(KEY_TOOL_PREVIEW, true))
    }

    @Test fun chatWritesDoNotPolluteOtherNamespaces() {
        val (registry, context) = fixture()
        registry.write("chat.returnKey", ConfigValue.Str("send"))
        registry.write("chat.keepScreenAwake", ConfigValue.Bool(true))
        registry.write("chat.toolPreview", ConfigValue.Bool(false))
        registry.write("chat.autoFocusAfterReply", ConfigValue.Bool(false))
        assertEquals(setOf(KEY_RETURN_KEY_BEHAVIOR, KEY_KEEP_SCREEN_AWAKE, KEY_TOOL_PREVIEW, KEY_AUTO_FOCUS_AFTER_REPLY),
            getAppearancePrefs(context).all.keys)
        assertTrue(context.stores.filterKeys { it != PREF_APPEARANCE }.values.all { it.values.isEmpty() })
    }

    @Test fun fontValuesKeepTheirSignedStorageOffsets() {
        val (registry, context) = fixture()
        val cases = listOf("xSmall", "small", "default", "medium", "large", "extraLarge")
        for ((path, key) in listOf("chat.inputFontSize" to KEY_FONT_CHAT_INPUT, "chat.messageFontSize" to KEY_FONT_MESSAGE)) {
            cases.forEachIndexed { index, value ->
                registry.write(path, ConfigValue.Str(value))
                assertEquals(index - 2, getAppearancePrefs(context).getInt(key, 99))
                assertEquals(ConfigValue.Str(value), registry.resolveField(path)!!.read())
            }
        }
    }

    @Test fun readsReflectUiChangesAndUnknownFontValuesFallBack() {
        val (registry, context) = fixture()
        getAppearancePrefs(context).edit().putInt(KEY_RETURN_KEY_BEHAVIOR, 1)
            .putBoolean(KEY_KEEP_SCREEN_AWAKE, true).putInt(KEY_FONT_CHAT_INPUT, 99).apply()
        assertEquals(ConfigValue.Str("send"), registry.resolveField("chat.returnKey")!!.read())
        assertEquals(ConfigValue.Bool(true), registry.resolveField("chat.keepScreenAwake")!!.read())
        assertEquals(ConfigValue.Str("default"), registry.resolveField("chat.inputFontSize")!!.read())
    }
}
