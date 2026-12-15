package com.usesenko.app.ui

import android.net.Uri
import coil.ImageLoader
import coil.decode.DataSource
import coil.decode.ImageSource
import coil.fetch.FetchResult
import coil.fetch.Fetcher
import coil.fetch.SourceResult
import coil.key.Keyer
import coil.request.Options
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.GuestPaths
import com.usesenko.app.sandbox.SandboxKernel
import java.io.File
import java.io.FileNotFoundException
import java.net.URLDecoder
import okio.Path.Companion.toOkioPath

/** Loads `senko://<folder>/<name>` images from the guest file system. */
class SenkoImageFetcher private constructor(private val uri: String) : Fetcher {

    override suspend fun fetch(): FetchResult {
        val guestPath = SenkoImagePaths.guestPath(uri)
        val file = SandboxKernel.resolveHostPath(guestPath)?.takeIf { it.exists() }
            ?: throw FileNotFoundException("senko image has no host file")
        return SourceResult(
            source = ImageSource(file.toOkioPath()),
            mimeType = SenkoImagePaths.mimeType(guestPath),
            dataSource = DataSource.DISK,
        )
    }

    class Factory : Fetcher.Factory<String> {
        override fun create(data: String, options: Options, imageLoader: ImageLoader): Fetcher? =
            if (data.startsWith(SenkoImagePaths.PREFIX)) SenkoImageFetcher(data) else null
    }

    class UriFactory : Fetcher.Factory<Uri> {
        override fun create(data: Uri, options: Options, imageLoader: ImageLoader): Fetcher? =
            if (data.scheme == SenkoImagePaths.SCHEME) SenkoImageFetcher(data.toString()) else null
    }

    class MtimeKeyer : Keyer<Uri> {
        override fun key(data: Uri, options: Options): String? =
            if (data.scheme == SenkoImagePaths.SCHEME) SenkoImagePaths.cacheKey(data.toString(), SandboxKernel::resolveHostPath) else null
    }

    class StringMtimeKeyer : Keyer<String> {
        override fun key(data: String, options: Options): String? =
            SenkoImagePaths.cacheKey(data, SandboxKernel::resolveHostPath)
    }
}

/** Android-free rules behind [SenkoImageFetcher]. */
internal object SenkoImagePaths {
    const val SCHEME = "senko"
    const val PREFIX = "$SCHEME://"

    private val imageTypes = mapOf(
        "jpg" to "image/jpeg", "jpeg" to "image/jpeg", "png" to "image/png", "gif" to "image/gif",
        "webp" to "image/webp", "bmp" to "image/bmp", "svg" to "image/svg+xml",
    )

    fun guestPath(uri: String): String {
        val encoded = uri.removePrefix(PREFIX).substringBefore('?')
        return "${GuestPaths.ROOT}/${percentDecoded(encoded)}"
    }

    /** In a path `+` is a literal plus. URLDecoder follows form rules, so it is shielded first. */
    private fun percentDecoded(path: String): String = try {
        URLDecoder.decode(path.replace("+", "%2B"), Charsets.UTF_8.name())
    } catch (_: IllegalArgumentException) {
        AppLogger.warning("SenkoImage", "Malformed escape in an image path; using it undecoded")
        path
    }

    fun mimeType(path: String): String? = imageTypes[path.substringAfterLast('.', "").lowercase()]

    /** The mtime in the key makes a file overwritten in place replace its cached bitmap. */
    fun cacheKey(uri: String, hostFile: (String) -> File?): String? {
        if (!uri.startsWith(PREFIX)) return null
        val modified = try {
            hostFile(guestPath(uri))?.lastModified() ?: 0L
        } catch (e: Exception) {
            AppLogger.warning("SenkoImage", "Cache key stat failed: ${e.javaClass.simpleName}")
            0L
        }
        return "$uri?mt=$modified"
    }
}
