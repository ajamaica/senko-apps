package com.usesenko.app.ui.components

import androidx.compose.runtime.mutableStateMapOf
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.usesenko.app.data.model.ModelEntry
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

enum class QuickTestKind { IMAGE_GEN, SPEECH_OUT, TRANSCRIPTION, TEXT }
sealed class QuickTestState {
    data object Running : QuickTestState()
    data class TextReply(val text: String) : QuickTestState()
    data class ImageReply(val data: ByteArray) : QuickTestState()
    data class AudioReply(val data: ByteArray) : QuickTestState()
    data class Failure(val message: String) : QuickTestState()
}

internal fun probePlan(inputs: List<String>, outputs: List<String>): List<QuickTestKind> {
    fun normalized(values: List<String>) = values.map { it.lowercase().removeSuffix("_input").removeSuffix("_output") }.toSet()
    val incoming = normalized(inputs)
    val outgoing = normalized(outputs)
    val capabilities = linkedMapOf(QuickTestKind.IMAGE_GEN to ("image" in outgoing),
        QuickTestKind.SPEECH_OUT to ("audio" in outgoing), QuickTestKind.TRANSCRIPTION to ("audio" in incoming),
        QuickTestKind.TEXT to (outgoing.isEmpty() || "text" in outgoing))
    return capabilities.filterValues { it }.keys.take(3).ifEmpty { listOf(QuickTestKind.TEXT) }
}

internal class ModelProbeSession(
    private val kinds: List<QuickTestKind>,
    private val scope: CoroutineScope,
    /** What runs one probe; the sheet hands in its current one after a recreation. */
    @Volatile var perform: suspend (QuickTestKind) -> QuickTestState,
) {
    data class Row(val kind: QuickTestKind, val result: QuickTestState = QuickTestState.Running, val elapsedMs: Long = 0)
    data class Snapshot(val generation: Long, val rows: List<Row>) {
        val running: Boolean get() = rows.any { it.result == QuickTestState.Running }
    }
    private val mutable = MutableStateFlow(Snapshot(0, kinds.map(::Row)))
    val state = mutable.asStateFlow()
    private var job: Job? = null

    fun start() {
        stop()
        val batch = mutable.value.generation
        mutable.value = Snapshot(batch, kinds.map(::Row))
        job = scope.launch {
            supervisorScope {
                kinds.forEach { kind -> launch {
                    val start = System.nanoTime()
                    val result = try { perform(kind) }
                        catch (cancelled: CancellationException) {
                            currentCoroutineContext().ensureActive()
                            QuickTestState.Failure("Cancelled")
                        } catch (error: Exception) { QuickTestState.Failure(error.message ?: error.javaClass.simpleName) }
                    currentCoroutineContext().ensureActive()
                    val elapsed = (System.nanoTime() - start) / 1_000_000
                    mutable.update { current ->
                        if (current.generation != batch) current else current.copy(rows = current.rows.map {
                            if (it.kind == kind) Row(kind, result, elapsed) else it
                        })
                    }
                } }
            }
        }
    }
    fun stop() {
        job?.cancel(); job = null
        mutable.update { it.copy(generation = it.generation + 1, rows = it.rows.map { row ->
            if (row.result == QuickTestState.Running) row.copy(result = QuickTestState.Failure("Cancelled")) else row
        }) }
    }
}

/**
 * The quick tests of a screen, kept across recreation: a sheet shown again for the same model entry gets the run it
 * had, with its result, and sends nothing again (each probe can be a paid request). A sheet that leaves for any
 * other reason stops its run. Runs are kept by entry id (provider and model), so the same model on another provider
 * is tested afresh. Each caller's open quick test is kept here too, so a rotation shows the sheet with its run.
 */
internal class ModelProbeHolder : ViewModel() {
    private val sessions = mutableMapOf<String, ModelProbeSession>()
    private val started = mutableSetOf<String>()
    private val open = mutableStateMapOf<String, ModelEntry>()

    // A sheet that leaves composition and is composed again at once (a recreation, whether or not the activity is
    // already marked as changing configurations when the composition is disposed) keeps its run and its open state:
    // a leave takes effect only after this grace, and coming back within it cancels the leave.
    private val pendingLeaves = mutableMapOf<String, Job>()

    private fun leaveLater(id: String, leave: () -> Unit) {
        pendingLeaves.remove(id)?.cancel()
        pendingLeaves[id] = viewModelScope.launch {
            delay(LEAVE_GRACE_MS)
            pendingLeaves.remove(id)
            leave()
        }
    }

    private fun stay(id: String) {
        pendingLeaves.remove(id)?.cancel()
    }

    /** The run for entry [key], made the first time; [ensureStarted] starts it once. A pending leave is cancelled. */
    fun session(key: String, kinds: List<QuickTestKind>, perform: suspend (QuickTestKind) -> QuickTestState): ModelProbeSession {
        stay("run:$key")
        return sessions[key]?.also { it.perform = perform } ?: ModelProbeSession(kinds, viewModelScope, perform).also { sessions[key] = it }
    }

    fun ensureStarted(key: String) {
        val session = sessions[key] ?: return
        if (started.add(key)) session.start()
    }

    /** The sheet of entry [key] left composition; unless it comes back at once (a recreation), its run stops. */
    fun left(key: String, changingConfigurations: Boolean) {
        if (!changingConfigurations) leaveLater("run:$key") { close(key) }
    }

    /** Stops the run of entry [key] now: the user closed its sheet. */
    fun close(key: String) {
        stay("run:$key")
        started.remove(key)
        sessions.remove(key)?.stop()
    }

    /** The entry whose quick test caller [tag] has open, or null. */
    fun openQuickTest(tag: String): ModelEntry? = open[tag]

    fun openQuickTest(tag: String, entry: ModelEntry) {
        stay("open:$tag")
        open[tag] = entry
    }

    /** Caller [tag]'s quick-test place is composed (again): a pending leave is cancelled. */
    fun quickTestShown(tag: String) = stay("open:$tag")

    /** Caller [tag] left composition; unless it comes back at once (a recreation), its quick test closes. */
    fun quickTestLeft(tag: String, changingConfigurations: Boolean) {
        if (!changingConfigurations) leaveLater("open:$tag") { open.remove(tag) }
    }

    /** The user closed caller [tag]'s quick test. */
    fun closeQuickTest(tag: String) {
        stay("open:$tag")
        open.remove(tag)
    }

    override fun onCleared() {
        pendingLeaves.clear()
        sessions.values.forEach { it.stop() }
        sessions.clear()
        started.clear()
    }

    private companion object {
        /** Long enough for a recreated screen to compose the sheet again; short for a sheet that is gone. */
        const val LEAVE_GRACE_MS = 1_000L
    }
}
