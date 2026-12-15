package com.usesenko.app.ui.components

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentResolver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoType
import androidx.core.content.FileProvider
import androidx.core.graphics.drawable.toBitmap
import coil.imageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.usesenko.app.R
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.util.UUID
import kotlin.coroutines.coroutineContext

@Composable
// style: exception (Camera and media overlays: an image action drawn white over the gallery)
internal fun ImageActionButton(icon: ImageVector, label: String, onClick: () -> Unit) {
    // style: exception (Camera and media overlays: an image action drawn white over the gallery)
    TextButton(onClick = onClick, colors = ButtonDefaults.textButtonColors(contentColor = Color.White)) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(SenkoIconSize.large))
            Text(label, style = SenkoType.caption)
        }
    }
}

internal suspend fun loadBitmap(context: Context, model: Any): Bitmap? = withContext(Dispatchers.IO) {
    try {
        val request = ImageRequest.Builder(context).data(model).allowHardware(false).build()
        (context.imageLoader.execute(request) as? SuccessResult)?.drawable?.toBitmap()
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) {
        null
    }
}

private fun encodePng(bitmap: Bitmap, output: OutputStream) {
    if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)) throw IOException("PNG encoding failed")
}

/** Cache files must outlive the action so the clipboard/receiver can read them. */
internal suspend fun stageGalleryImage(context: Context, model: Any): Uri {
    val bitmap = loadBitmap(context, model) ?: throw IOException(context.getString(R.string.image_load_failed_toast))
    return withContext(Dispatchers.IO) {
        val folder = File(context.cacheDir, "share")
        if (!folder.isDirectory && !folder.mkdirs()) throw IOException("Cannot create image cache")
        val file = File(folder, "image-${UUID.randomUUID()}.png")
        try {
            coroutineContext.ensureActive()
            file.outputStream().use { encodePng(bitmap, it) }
            coroutineContext.ensureActive()
            FileProvider.getUriForFile(context, context.packageName + ".fileprovider", file)
        } catch (failure: Exception) {
            file.delete()
            throw failure
        }
    }
}

internal suspend fun copyGalleryImage(context: Context, model: Any): Uri {
    val uri = stageGalleryImage(context, model)
    withContext(Dispatchers.Main) {
        val clipboard = context.getSystemService(ClipboardManager::class.java)
            ?: throw IOException("Clipboard unavailable")
        clipboard.setPrimaryClip(ClipData.newUri(context.contentResolver, "image", uri))
    }
    return uri
}

/** [notify] shows the result: a passing note over the gallery (main thread). */
internal fun copyBitmapToClipboard(context: Context, scope: CoroutineScope, model: Any, notify: (String, Boolean) -> Unit) {
    scope.launch {
        try {
            copyGalleryImage(context, model)
            withContext(Dispatchers.Main) { notify(context.getString(R.string.image_copied_toast), true) }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            withContext(Dispatchers.Main) { notify(context.getString(R.string.image_copy_failed_toast, failure.message.orEmpty()), false) }
        }
    }
}

internal suspend fun galleryImageShareIntent(context: Context, model: Any): Intent {
    val uri = stageGalleryImage(context, model)
    return Intent(Intent.ACTION_SEND).apply {
        type = "image/png"
        putExtra(Intent.EXTRA_STREAM, uri)
        clipData = ClipData.newRawUri("image", uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
    }
}

/** [onFailed] shows why the share could not start (main thread): a passing note over the gallery. */
internal suspend fun shareImage(context: Context, model: Any, onFailed: (String) -> Unit) {
    try {
        val send = galleryImageShareIntent(context, model)
        withContext(Dispatchers.Main) {
            val chooser = Intent.createChooser(send, context.getString(R.string.image_share_chooser_title))
            chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(chooser)
        }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (failure: Exception) {
        withContext(Dispatchers.Main) { onFailed(context.getString(R.string.image_share_failed_toast, failure.message.orEmpty())) }
    }
}

/** A failed write must not leave a visible or permanently pending gallery row. */
internal fun publishGalleryImage(resolver: ContentResolver, bitmap: Bitmap, name: String): Uri {
    val metadata = ContentValues().apply {
        put(MediaStore.Images.Media.DISPLAY_NAME, name)
        put(MediaStore.Images.Media.MIME_TYPE, "image/png")
        put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/Senko")
        put(MediaStore.Images.Media.IS_PENDING, 1)
    }
    val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, metadata)
        ?: throw IOException("Cannot create gallery image")
    try {
        val output = resolver.openOutputStream(uri) ?: throw IOException("Cannot open gallery image")
        output.use { encodePng(bitmap, it) }
        val published = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
        if (resolver.update(uri, published, null, null) != 1) throw IOException("Cannot publish gallery image")
        return uri
    } catch (failure: Exception) {
        try { resolver.delete(uri, null, null) } catch (cleanup: Exception) { failure.addSuppressed(cleanup) }
        throw failure
    }
}

internal fun writeLegacyGalleryImage(bitmap: Bitmap, directory: File, name: String): File {
    if (!directory.isDirectory && !directory.mkdirs()) throw IOException("Cannot create Pictures folder")
    val pending = File.createTempFile(".image-", ".tmp", directory)
    try {
        pending.outputStream().use { encodePng(bitmap, it) }
        val image = File(directory, name)
        if (!pending.renameTo(image)) throw IOException("Cannot publish gallery image")
        return image
    } finally { pending.delete() }
}

internal suspend fun saveToGallery(context: Context, bitmap: Bitmap): Boolean = withContext(Dispatchers.IO) {
    try {
        coroutineContext.ensureActive()
        val name = "senko_${UUID.randomUUID()}.png"
        if (Build.VERSION.SDK_INT >= 29) {
            publishGalleryImage(context.contentResolver, bitmap, name)
        } else {
            @Suppress("DEPRECATION")
            val pictures = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES)
            val image = writeLegacyGalleryImage(bitmap, File(pictures, "Senko"), name)
            MediaScannerConnection.scanFile(context, arrayOf(image.path), arrayOf("image/png"), null)
        }
        true
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) {
        false
    }
}
