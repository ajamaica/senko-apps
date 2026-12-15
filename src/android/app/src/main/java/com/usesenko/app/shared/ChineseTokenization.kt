package com.usesenko.app.shared

import android.content.Context
import android.util.Log
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.CancellationException

internal class JiebaEngine(context: Context) {
    private val application = context.applicationContext

    private val dictionary = DictionaryLoad(
        intact = {
            preferences().getInt("jieba_dict_version", -1) == 1 && MODELS.all { File(directory(), it).exists() }
        },
        copy = {
            directory().mkdirs()
            for (name in MODELS) ModelAssetCopy.replace(File(directory(), name), application.assets.open("jieba/$name"))
            preferences().edit().putInt("jieba_dict_version", 1).apply()
        },
        load = { nativeInit(directory().absolutePath) },
        report = { message, failure -> Log.e("JiebaEngine", message, failure) },
    )

    private fun directory() = File(application.filesDir, "jieba")
    private fun preferences() = application.getSharedPreferences("text_segmenter", 0)

    val isReady: Boolean get() = dictionary.isReady

    fun ensureInitialized(): Boolean = dictionary.ensure()

    fun segment(text: String): List<String> =
        if (text.isEmpty() || !ensureInitialized()) emptyList()
        else nativeSegment(text).asList()

    fun segmentForSearch(text: String): List<String> =
        if (text.isEmpty() || !ensureInitialized()) emptyList()
        else nativeSegmentForSearch(text).asList()

    fun posTag(text: String): List<Pair<String, String>> {
        if (text.isEmpty() || !ensureInitialized()) return emptyList()
        val entries = nativePosTag(text)
        return List(entries.size / 2) { index ->
            entries[index * 2] to entries[index * 2 + 1]
        }
    }

    private external fun nativeInit(dictionaryDir: String): Boolean
    private external fun nativeSegment(text: String): Array<String>
    private external fun nativeSegmentForSearch(text: String): Array<String>
    private external fun nativePosTag(text: String): Array<String>

    companion object {
        private val MODELS = listOf("jieba.dict.utf8", "hmm_model.utf8")

        init {
            System.loadLibrary("jieba_jni")
        }
    }
}

/**
 * Gets the dictionary and the model loaded, once per process. [intact] says whether the copies in
 * the app's files are the current ones, [copy] writes them again from the bundled files, [load]
 * hands them to the native library and answers false when it will not take them (a file that is
 * missing, unreadable or empty).
 *
 * A refused load is repaired once: the bundled files are copied again and the load is tried a
 * second time. If that fails too, or anything throws, this launch gives up: one error line, and
 * every later call answers false at once, so the caller falls back to the system's word breaker
 * without paying for a copy on every text.
 */
internal class DictionaryLoad(
    private val intact: () -> Boolean,
    private val copy: () -> Unit,
    private val load: () -> Boolean,
    private val report: (message: String, failure: Throwable?) -> Unit,
) {
    @Volatile
    var isReady = false
        private set

    private var gaveUp = false

    @Synchronized
    fun ensure(): Boolean {
        if (isReady) return true
        if (gaveUp) return false
        try {
            var copied = false
            if (!intact()) {
                copy()
                copied = true
            }
            isReady = load()
            // Files copied a moment ago are the bundled ones already; copying them again changes nothing.
            if (!isReady && !copied) {
                copy()
                isReady = load()
            }
            if (!isReady) {
                gaveUp = true
                report("Chinese dictionary did not load; using the system word breaker until the next launch", null)
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Throwable) {
            gaveUp = true
            report("Chinese dictionary could not be prepared; using the system word breaker until the next launch", failure)
        }
        return isReady
    }
}

internal object ModelAssetCopy {
    fun replace(destination: File, input: InputStream) {
        var staged: File? = null
        try {
            input.use { source ->
                if (destination.isDirectory) throw IOException("Model destination is a directory")
                val temporary = File.createTempFile(".model-", ".tmp", destination.parentFile)
                staged = temporary
                temporary.outputStream().use { output -> source.copyTo(output) }
            }
            Files.move(
                checkNotNull(staged).toPath(),
                destination.toPath(),
                StandardCopyOption.ATOMIC_MOVE,
                StandardCopyOption.REPLACE_EXISTING,
            )
        } finally {
            staged?.delete()
        }
    }
}
