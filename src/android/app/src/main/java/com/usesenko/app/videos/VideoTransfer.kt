package com.usesenko.app.videos

import java.io.File
import java.io.InputStream
import java.io.Closeable
import androidx.annotation.StringRes
import com.usesenko.app.R
import kotlinx.coroutines.CancellationException
import kotlin.contracts.ExperimentalContracts
import kotlin.contracts.contract

/** A failure the person reads: its text is a string resource, resolved where the error shows (VideosModel.message). */
internal class VideoUserError(@StringRes val text: Int, vararg val args: Any) : IllegalStateException()

/** `check` with a translated message. */
@OptIn(ExperimentalContracts::class)
internal fun videoCheck(value: Boolean, @StringRes text: Int) {
    contract { returns() implies value }
    if (!value) throw VideoUserError(text)
}

/** `checkNotNull` with a translated message. */
internal fun <T : Any> videoNotNull(value: T?, @StringRes text: Int): T = value ?: throw VideoUserError(text)

/** `error` with a translated message. */
internal fun videoFail(@StringRes text: Int, vararg args: Any): Nothing = throw VideoUserError(text, *args)

internal class VideoTransfer : Closeable {
    val token = NativeVideos.transfer(0, 0).also { videoCheck(it != 0L, R.string.videos_err_transfers) }
    fun cancel() { NativeVideos.transfer(1, token) }
    val fraction: Double? get() {
        val total = NativeVideos.transfer(3, token)
        return if (total <= 0) null else (NativeVideos.transfer(2, token).toDouble() / total).coerceIn(0.0, 1.0)
    }
    fun check() {
        if (NativeVideos.transfer(5, token, NativeVideos.transfer(2, token), NativeVideos.transfer(3, token)) != 0L) throw CancellationException("Transfer cancelled.")
    }
    fun copy(input: InputStream, destination: File, size: Long = 0, limit: Long = 2L shl 30) {
        videoCheck(size <= limit, R.string.videos_err_file_limit)
        try {
            destination.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                var done = 0L
                while (true) {
                    if (NativeVideos.transfer(5, token, done, size) != 0L) throw CancellationException("Transfer cancelled.")
                    val count = input.read(buffer)
                    if (count < 0) break
                    done += count
                    videoCheck(done <= limit, R.string.videos_err_file_limit)
                    output.write(buffer, 0, count)
                }
                output.fd.sync()
                if (NativeVideos.transfer(5, token, done, maxOf(done, size)) != 0L) throw CancellationException("Transfer cancelled.")
            }
        } catch (error: Exception) { destination.delete(); throw error }
    }
    override fun close() { NativeVideos.transfer(4, token) }
}
