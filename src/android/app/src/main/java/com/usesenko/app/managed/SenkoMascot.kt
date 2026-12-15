package com.usesenko.app.managed

import android.content.Context
import android.graphics.BitmapFactory
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import com.usesenko.app.ui.settings.KEY_SHOW_MASCOT
import com.usesenko.app.ui.settings.getAppearancePrefs
import java.io.File
import java.time.LocalDate
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json

private val DAY = Regex("""\d{4}-\d{2}-\d{2}""")
private val IMAGE = Regex("""[a-z0-9-]{1,64}\.png""")

@Serializable data class SenkoMascotEvent(
    val id: String,
    /** Inclusive yyyy-MM-dd days, so plain string comparison orders them. */
    val starts: String,
    val ends: String,
    val image: String,
) {
    /** [image] becomes a file name on disk, so it never passes through unchecked. */
    val wellFormed: Boolean get() = DAY.matches(starts) && DAY.matches(ends) && IMAGE.matches(image)
    fun covers(day: String) = day in starts..ends
}

@Serializable data class SenkoMascotSchedule(val events: List<SenkoMascotEvent>)

/** The saved schedule and art; see [SenkoMascot]. */
internal class SenkoMascotCache(
    private val directory: File,
    private val today: () -> LocalDate,
    private val nowMillis: () -> Long,
    private val readNextCheck: () -> Long,
    private val writeNextCheck: (Long) -> Unit,
    private val loadEvents: suspend () -> List<SenkoMascotEvent>,
    private val loadImage: suspend (String) -> ByteArray?,
    private val isUsableImage: (ByteArray) -> Boolean,
) {
    private val serializer = ListSerializer(SenkoMascotEvent.serializer())
    private val json = Json { ignoreUnknownKeys = true }
    private val eventsFile = File(directory, "events.json")
    @Volatile private var events: List<SenkoMascotEvent> = runCatching {
        json.decodeFromString(serializer, eventsFile.readText()).filter { it.wellFormed }
    }.getOrDefault(emptyList())

    fun activeImage(): File? {
        val day = today().toString()
        return events.firstOrNull { it.covers(day) }?.let { File(directory, it.image) }?.takeIf { it.isFile }
    }

    /** A longer wait than any schedule means the device clock moved back. */
    val due: Boolean get() = (readNextCheck() - nowMillis()).let { it <= 0 || it > CHECK_INTERVAL_MILLIS }

    /**
     * Saves upcoming art ahead of its dates and forgets anything withdrawn.
     * A cancelled refresh leaves the saved schedule and the next check alone.
     */
    suspend fun refresh() {
        val remote = runCatching { loadEvents() }.getOrNull()
        coroutineContext.ensureActive()
        if (remote == null) { writeNextCheck(nowMillis() + RETRY_INTERVAL_MILLIS); return }
        val day = today().toString()
        val horizon = today().plusDays(LEAD_DAYS).toString()
        directory.mkdirs()
        var complete = true
        val kept = remote.filter { it.wellFormed && it.ends >= day && it.starts <= horizon }.filter { event ->
            ensureImage(event.image).also {
                coroutineContext.ensureActive()
                if (!it) complete = false
            }
        }
        events = kept
        runCatching { replace(eventsFile, json.encodeToString(serializer, kept).toByteArray()) }
        val keep = kept.map { it.image }.toSet() + eventsFile.name
        directory.listFiles()?.filter { it.name !in keep }?.forEach { it.delete() }
        writeNextCheck(nowMillis() + if (complete) CHECK_INTERVAL_MILLIS else RETRY_INTERVAL_MILLIS)
    }

    private suspend fun ensureImage(name: String): Boolean {
        val file = File(directory, name)
        if (file.isFile) return true
        val data = runCatching { loadImage(name) }.getOrNull()?.takeIf(isUsableImage) ?: return false
        return runCatching { replace(file, data) }.isSuccess
    }

    private fun replace(file: File, data: ByteArray) {
        val partial = File(directory, "${file.name}.partial")
        partial.writeBytes(data)
        if (!partial.renameTo(file)) { partial.delete(); throw java.io.IOException("Could not save ${file.name}") }
    }

    companion object {
        const val CHECK_INTERVAL_MILLIS = 6 * 60 * 60 * 1000L
        const val RETRY_INTERVAL_MILLIS = 60 * 60 * 1000L
        const val LEAD_DAYS = 14L
        const val MAX_IMAGE_BYTES = 1_000_000L
        const val MAX_IMAGE_PIXELS = 2048
        private val PNG = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
        fun isPng(data: ByteArray) = data.size >= PNG.size && PNG.indices.all { data[it] == PNG[it] }
    }
}

/**
 * Holiday art for the Home cat. Home never waits on the network: it draws the
 * bundled cat unless art for today is already on disk, and new art only takes
 * effect the next time Home appears. Add events in docs/mascot/README.md.
 */
class SenkoMascot private constructor(context: Context) {
    private val prefs = getAppearancePrefs(context)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var refreshJob: Job? = null
    private val client by lazy { SenkoApiClient.get(context) }
    private val cache = SenkoMascotCache(
        directory = File(context.cacheDir, "senko-mascot"),
        today = { LocalDate.now() },
        nowMillis = System::currentTimeMillis,
        readNextCheck = { prefs.getLong(KEY_NEXT_CHECK, 0) },
        writeNextCheck = { prefs.edit().putLong(KEY_NEXT_CHECK, it).apply() },
        loadEvents = { client.mascotEvents().events },
        loadImage = { client.mascotImage(it, SenkoMascotCache.MAX_IMAGE_BYTES) },
        isUsableImage = ::isUsableImage,
    )
    private var shownImage: String? = null

    var enabled by mutableStateOf(prefs.getBoolean(KEY_SHOW_MASCOT, true))
        private set
    /** Null means the bundled cat. */
    var eventImage by mutableStateOf<ImageBitmap?>(null)
        private set

    init { showCurrent() }

    fun updateEnabled(value: Boolean) {
        enabled = value
        prefs.edit().putBoolean(KEY_SHOW_MASCOT, value).apply()
        if (!value) refreshJob?.cancel()
    }

    fun onHomeVisible() {
        showCurrent()
        if (enabled && cache.due && refreshJob?.isActive != true) refreshJob = scope.launch { cache.refresh() }
    }

    private fun showCurrent() {
        val file = cache.activeImage()
        if (file?.name == shownImage) return
        val image = file?.let { BitmapFactory.decodeFile(it.path) }?.asImageBitmap()
        shownImage = file?.name?.takeIf { image != null }
        eventImage = image
    }

    private fun isUsableImage(data: ByteArray): Boolean {
        if (data.size > SenkoMascotCache.MAX_IMAGE_BYTES || !SenkoMascotCache.isPng(data)) return false
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(data, 0, data.size, bounds)
        return bounds.outWidth in 1..SenkoMascotCache.MAX_IMAGE_PIXELS &&
            bounds.outHeight in 1..SenkoMascotCache.MAX_IMAGE_PIXELS
    }

    companion object {
        private const val KEY_NEXT_CHECK = "home_mascot_next_check"
        @Volatile private var instance: SenkoMascot? = null
        fun get(context: Context): SenkoMascot = instance ?: synchronized(this) {
            instance ?: SenkoMascot(context.applicationContext).also { instance = it }
        }
    }
}
