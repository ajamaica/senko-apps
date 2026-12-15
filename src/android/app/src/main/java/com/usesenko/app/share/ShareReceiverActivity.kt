package com.usesenko.app.share

import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Parcelable
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.lifecycle.lifecycleScope
import com.usesenko.app.MainActivity
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.office.sheets.SheetsOpenActivity
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** Takes what other apps send and hands it to a chat. */
class ShareReceiverActivity : ComponentActivity() {
    private data class CollectedShare(
        val items: List<PendingShare.Item>,
        val providerDocument: String? = null,
    )

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(LocaleWrap.wrap(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        afterCurrentEvent {
            val collected = withContext(Dispatchers.IO) {
                try {
                    ShareIntake(this@ShareReceiverActivity, intent).collect()
                } catch (error: Exception) {
                    AppLogger.warning("ShareReceiver", "cannot receive shared content: ${error.message}")
                    CollectedShare(emptyList())
                }
            }
            val document = collected.providerDocument
            if (document == null) openChat(collected.items) else offerProvider(document, collected.items)
        }
    }

    private fun afterCurrentEvent(action: suspend () -> Unit) {
        window.decorView.post {
            if (!isFinishing && !isDestroyed) lifecycleScope.launch { action() }
        }
    }

    private fun offerProvider(document: String, items: List<PendingShare.Item>) {
        AlertDialog.Builder(this)
            .setTitle(R.string.share_provider_json_title)
            .setMessage(R.string.share_provider_json_message)
            .setPositiveButton(R.string.share_provider_json_import) { _, _ ->
                afterCurrentEvent { importProvider(document) }
            }
            .setNegativeButton(R.string.share_provider_json_attach) { _, _ ->
                afterCurrentEvent { openChat(items) }
            }
            .setOnCancelListener { afterCurrentEvent { openChat(items) } }
            .show()
    }

    private suspend fun importProvider(document: String) {
        val imported = withContext(Dispatchers.IO) { importedProviderName(document) }
        val message = if (imported == null) getString(R.string.share_provider_json_import_failed)
            else getString(R.string.share_provider_json_imported, imported)
        // style: exception (System alerts, menus and lists: a toast with no screen; this activity finishes or the share is consumed off screen)
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
        finish()
    }

    private fun importedProviderName(document: String): String? {
        val repository = (application as SenkoApp).providerRepositoryOrNull
        if (repository == null) {
            AppLogger.warning("ShareReceiver", "providerRepository unavailable; cannot import")
            return null
        }
        return try {
            repository.importInstanceJSON(document).also { name ->
                if (name == null) AppLogger.warning("ShareReceiver", "importInstanceJSON returned null")
                else AppLogger.info("ShareReceiver", "imported provider \"$name\" from shared JSON")
            }
        } catch (error: Exception) {
            AppLogger.warning("ShareReceiver", "provider import failed: ${error.message}")
            null
        }
    }

    private suspend fun openChat(items: List<PendingShare.Item>) {
        if (items.isEmpty()) AppLogger.info("ShareReceiver", "no shareable items extracted")
        else SharedShareStore.savePendingShare(this, PendingShare(items, System.currentTimeMillis()))
        fun launch(flags: Int) {
            startActivity(Intent(this, MainActivity::class.java)
                .putExtra("shared_content", true)
                .addFlags(flags))
        }
        val outcome = ShareHandoffPolicy.handOff(
            primary = { launch(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP) },
            fallback = { launch(Intent.FLAG_ACTIVITY_NEW_TASK) },
            onError = { stage, error ->
                AppLogger.error("ShareReceiver", "$stage startActivity(MainActivity) failed: ${error.javaClass.simpleName}: ${error.message}")
            },
        )
        if (outcome == ShareHandoffPolicy.Outcome.FAILED) {
            // style: exception (System alerts, menus and lists: a toast with no screen; this activity finishes or the share is consumed off screen)
            Toast.makeText(this, R.string.share_open_app_failed, Toast.LENGTH_LONG).show()
        }
        finish()
    }

    /** Reads the incoming intent and stages its files. Blocking: call it off the main thread. */
    private class ShareIntake(private val context: Context, private val intent: Intent) {
        private val directory get() = SharedShareStore.sharedFileDirectory(context)

        fun collect(): CollectedShare {
            val incoming = receive()
            val attachment = incoming.items.singleOrNull()
                ?.takeIf { it.kind == PendingShare.Item.Kind.ATTACHMENT }
            return incoming.copy(providerDocument = attachment?.let { ProviderDocument.read(File(directory, it.value)) })
        }

        @Suppress("DEPRECATION")
        private fun receive(): CollectedShare = when (intent.action) {
            Intent.ACTION_SEND ->
                if (intent.type == "text/plain") receiveText(intent.getStringExtra(Intent.EXTRA_TEXT))
                else receiveFile(intent.getParcelableExtra(Intent.EXTRA_STREAM), intent.type)
            Intent.ACTION_PROCESS_TEXT ->
                receiveText(intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString())
            Intent.ACTION_SEND_MULTIPLE -> CollectedShare(
                intent.getParcelableArrayListExtra<Parcelable>(Intent.EXTRA_STREAM)
                    ?.filterIsInstance<Uri>().orEmpty()
                    .mapNotNull { uri -> copyAttachment(uri, intent.type)?.let(::attachment) },
            )
            Intent.ACTION_VIEW -> receiveViewed()
            else -> {
                AppLogger.warning("ShareReceiver", "unhandled action: ${intent.action}")
                CollectedShare(emptyList())
            }
        }

        private fun receiveViewed(): CollectedShare {
            val uri = intent.data
            if (uri == null) {
                AppLogger.warning("ShareReceiver", "ACTION_VIEW with no data uri")
                return CollectedShare(emptyList())
            }
            val type = (intent.type ?: context.contentResolver.getType(uri)).orEmpty()
            AppLogger.info("ShareReceiver", "ACTION_VIEW uri=${com.usesenko.app.util.SecretRedaction.address(uri.toString())} type=$type")
            return receiveFile(uri, type)
        }

        private fun attachment(file: File) = PendingShare.Item(PendingShare.Item.Kind.ATTACHMENT, file.name)

        private fun receiveText(text: String?): CollectedShare =
            CollectedShare(text?.takeIf { it.isNotBlank() }?.let {
                listOf(if (it.length <= 1000) PendingShare.Item(PendingShare.Item.Kind.INLINE_TEXT, it)
                else attachment(stageText(it)))
            }.orEmpty())

        private fun stageText(text: String): File {
            val file = File(directory, "shared-text-${uniqueSuffix()}.txt")
            try {
                file.writeText(text, Charsets.UTF_8)
                return file
            } catch (error: Exception) {
                file.delete()
                throw error
            }
        }

        private fun receiveFile(uri: Uri?, type: String?): CollectedShare {
            val file = uri?.let { copyAttachment(it, type) } ?: return CollectedShare(emptyList())
            return CollectedShare(listOf(attachment(file)))
        }

        private fun copyAttachment(uri: Uri, type: String?): File? {
            if (SheetsOpenActivity.isOwnProvider(context, uri)) {
                AppLogger.warning("ShareReceiver", "refused one of Senko's own providers")
                return null
            }
            val local = if (uri.scheme.equals("file", ignoreCase = true)) {
                ShareFilePolicy.open(uri.path, ShareFilePolicy.privateRoots(context)) ?: run {
                    AppLogger.warning("ShareReceiver", "refused a file inside Senko's own storage, or no file")
                    return null
                }
            } else null
            var destination: File? = null
            return try {
                (local?.let { android.os.ParcelFileDescriptor.AutoCloseInputStream(it) } ?: context.contentResolver.openInputStream(uri))?.use { source ->
                    File(directory, namePrefix(type) + uniqueSuffix() + extension(uri, type)).also { file ->
                        destination = file
                        file.outputStream().use { output -> source.copyTo(output) }
                    }
                }
            } catch (error: Exception) {
                destination?.delete()
                AppLogger.warning("ShareReceiver", "copyUriToStaging(${com.usesenko.app.util.SecretRedaction.address(uri.toString())}): ${error.message}")
                null
            }
        }

        private fun uniqueSuffix() = UUID.randomUUID().toString().take(8)

        private fun namePrefix(type: String?) = when {
            type?.startsWith("image/") == true -> "shared-image-"
            type?.startsWith("video/") == true -> "shared-video-"
            else -> "shared-"
        }

        private fun extension(uri: Uri, type: String?): String {
            val mimeExtension = type?.substringBefore(';')?.trim()?.lowercase()
                ?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
            return (mimeExtension?.takeIf { it.isNotEmpty() }
                ?: MimeTypeMap.getFileExtensionFromUrl(uri.toString()))
                .takeIf { it.isNotEmpty() }?.let { ".$it" }.orEmpty()
        }
    }

    /** Recognises a shared file as an exported provider, which earns the import dialog. */
    private object ProviderDocument {
        private const val LIMIT = 1_000_000

        fun read(file: File): String? {
            if (!file.extension.equals("json", ignoreCase = true) || file.length() > LIMIT) return null
            return try {
                readBounded(file)?.takeIf(::isProviderDocument)
            } catch (_: Exception) {
                null
            }
        }

        /** The file can grow after the length check, so the read enforces the limit again. */
        private fun readBounded(file: File): String? = file.inputStream().use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            var total = 0
            while (true) {
                val count = input.read(buffer, 0, minOf(buffer.size, LIMIT + 1 - total))
                if (count < 0) break
                total += count
                if (total > LIMIT) return null
                output.write(buffer, 0, count)
            }
            output.toString(Charsets.UTF_8.name())
        }

        private fun isProviderDocument(text: String): Boolean = try {
            val value = JSONObject(text)
            value.optString("providerType", "").isNotEmpty() &&
                value.optString("credentialType", "").isNotEmpty() &&
                value.optJSONArray("models") != null
        } catch (_: Exception) {
            false
        }
    }
}
