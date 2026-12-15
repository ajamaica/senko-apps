package com.usesenko.app.ui.chat

import com.usesenko.app.data.FileMentionIndex
import com.usesenko.app.data.storage.MediaStore
import kotlinx.coroutines.flow.MutableStateFlow
import java.io.File
import java.lang.reflect.Field

/**
 * Test-only way to reach ChatViewModel members without its Android
 * dependency graph (Context, Room, provider config).
 *
 * The VM is allocated WITHOUT running its constructor, so nothing is
 * initialised: no viewModelScope, no init block, no loadSession. The
 * harness then installs exactly the state a test needs, by field name.
 * Only functions that read nothing beyond the installed fields can be
 * exercised this way; that is deliberate, because those are the pure
 * decision paths the chat-core rewrite must keep byte-for-byte.
 *
 * Field names are part of the VM's internal contract (other
 * ChatViewModel*.kt files read them), so the same harness drives both the
 * pre-rewrite and the post-rewrite code.
 */
internal object ChatVmHarness {

    // sun.misc.Unsafe is not on the android.jar compile classpath, so it is
    // reached reflectively; the JVM running the tests always has it.
    private val unsafe: Any by lazy {
        val f = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe")
        f.isAccessible = true
        f.get(null)
    }
    private val allocateInstance by lazy {
        unsafe.javaClass.getMethod("allocateInstance", Class::class.java)
    }

    @Suppress("UNCHECKED_CAST")
    fun <T> allocate(type: Class<T>): T = allocateInstance.invoke(unsafe, type) as T

    private fun findField(type: Class<*>, name: String): Field {
        var c: Class<*>? = type
        while (c != null) {
            c.declaredFields.firstOrNull { it.name == name }?.let {
                it.isAccessible = true
                return it
            }
            c = c.superclass
        }
        error("no field '$name' on ${type.name}")
    }

    fun set(target: Any, name: String, value: Any?) {
        findField(target.javaClass, name).set(target, value)
    }

    /** Like [set], for fields only some versions of the VM declare. */
    fun setIfDeclared(target: Any, name: String, value: Any?) {
        val f = runCatching { findField(target.javaClass, name) }.getOrNull() ?: return
        f.set(target, value)
    }

    /** A VM with the composer, slash and mention state installed at their defaults. */
    fun composerVm(
        sessionId: String = "session-1",
        mentionEntries: List<FileMentionIndex.Entry> = emptyList(),
        mentionIndexDir: File? = null,
    ): ChatViewModel {
        val vm = allocate(ChatViewModel::class.java)
        set(vm, "sessionId", sessionId)
        set(vm, "realSessionId", sessionId)
        set(vm, "_inputText", MutableStateFlow(""))
        set(vm, "_pendingCaret", MutableStateFlow<Int?>(null))
        set(vm, "_showSlashMenu", MutableStateFlow(false))
        set(vm, "_slashFilter", MutableStateFlow(""))
        set(vm, "_slashMenuSelectedIndex", MutableStateFlow(-1))
        set(vm, "savedInputBeforeSlash", null)
        set(vm, "_showMentionMenu", MutableStateFlow(false))
        set(vm, "_mentionFilter", MutableStateFlow(""))
        set(vm, "_mentionAnchor", MutableStateFlow(-1))
        set(vm, "_mentionSelectedIndex", MutableStateFlow(-1))
        set(vm, "mentionEntries", MutableStateFlow(mentionEntries))
        val dir = mentionIndexDir ?: kotlin.io.path.createTempDirectory("mention").toFile()
        // A cancelled scope: opening the picker asks for a rescan, and a real
        // scan would publish on Dispatchers.Main, which unit tests lack (the
        // failure then surfaces in an unrelated coroutine test).
        val idle = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Job().apply { cancel() })
        set(vm, "fileMentionIndex\$delegate", lazyOf(FileMentionIndex(filesDir = dir, scope = idle)))
        return vm
    }

    /** A VM whose stored-message decoders resolve media under [mediaDir]. */
    fun decoderVm(mediaDir: File): ChatViewModel {
        val vm = allocate(ChatViewModel::class.java)
        val store = allocate(MediaStore::class.java)
        set(store, "mediaBaseDir", mediaDir)
        set(vm, "mediaStore", store)
        set(vm, "currentModel", null)
        // Pre-rewrite VMs keep the reminder pattern as an instance field.
        setIfDeclared(
            vm,
            "systemReminderRegex",
            Regex("\\s*<system-reminder>.*?</system-reminder>\\s*", RegexOption.DOT_MATCHES_ALL),
        )
        return vm
    }

    /** A VM with the message list and the long-session window cap installed. */
    fun windowVm(messages: List<ChatMessage>, cap: Int = ChatViewModel.INITIAL_VISIBLE_MESSAGE_CAP): ChatViewModel {
        val vm = allocate(ChatViewModel::class.java)
        set(vm, "_messages", MutableStateFlow(messages))
        set(vm, "_visibleMessageCap", MutableStateFlow(cap))
        set(vm, "_inputText", MutableStateFlow(""))
        set(vm, "_pendingCaret", MutableStateFlow<Int?>(null))
        set(vm, "streamFlushStates", HashMap<String, ChatViewModel.StreamFlushState>())
        return vm
    }

    @Suppress("UNCHECKED_CAST")
    fun <T> flow(vm: ChatViewModel, name: String): MutableStateFlow<T> =
        findField(vm.javaClass, name).get(vm) as MutableStateFlow<T>
}
