package com.usesenko.app.office.sheets

import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoRadius
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.SenkoTheme
import androidx.lifecycle.lifecycleScope
import com.usesenko.app.R
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.sheets.core.SheetsEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException

/**
 * "Open with Senko Sheets" from another app (Files, mail, chat apps): copies the `.xlsx`, `.xlsm`, `.csv` or
 * `.tsv` into the Documents folder under a unique name, after the engine has opened it once (so a file
 * that isn't a spreadsheet never enters the list), then shows it on the Sheets screen. Exported only
 * for ACTION_VIEW; it never takes a path from the caller.
 */
class SheetsOpenActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val uri = intent?.data
        if (savedInstanceState != null || intent?.action != Intent.ACTION_VIEW || uri == null) {
            finish()
            return
        }
        // A large file takes a moment to copy and check: say so over the caller's screen.
        setContent {
            SenkoTheme {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Surface(shape = RoundedCornerShape(SenkoRadius.lg), tonalElevation = 6.dp, shadowElevation = 6.dp) {
                        Row(Modifier.padding(horizontal = 24.dp, vertical = 20.dp), verticalAlignment = Alignment.CenterVertically) {
                            SenkoSpinner()
                            Spacer(Modifier.width(16.dp))
                            Text(stringResource(R.string.sheets_opening), style = MaterialTheme.typography.bodyLarge)
                        }
                    }
                }
            }
        }
        lifecycleScope.launch {
            val file = if (isOwnProvider(this@SheetsOpenActivity, uri)) null
            else runCatching { import(this@SheetsOpenActivity, uri, intent.type) }.getOrNull()
            if (file != null) {
                startActivity(SheetsActivity.intent(this@SheetsOpenActivity, file))
            } else {
                // style: exception (System alerts, menus and lists: a toast with no screen; this activity finishes right after, over the caller's screen)
                Toast.makeText(this@SheetsOpenActivity, R.string.sheets_open_in_failed, Toast.LENGTH_LONG).show()
            }
            finish()
        }
    }

    companion object {
        /** Larger files are refused before copying; the engine holds the whole file in memory. */
        const val MAX_SIZE = 64L shl 20

        /**
         * Copies [uri] in and returns the new file, or null when it isn't a spreadsheet the engine opens. [asWorkbook]
         * (R5, Import into New Spreadsheet): a CSV or TSV becomes a new `.xlsx` of the same name instead, its contents
         * read by the engine and saved as a workbook (`SS_SAVE_AS xlsx`), so sheets and formatting can be added.
         */
        suspend fun import(context: Context, uri: Uri, type: String?, asWorkbook: Boolean = false): File? {
            val (name, size) = withContext(Dispatchers.IO) { describe(context, uri) }
            if (size != null && size > MAX_SIZE) return null
            val display = name?.let { File(it).name }
            val extension = display?.let(SheetFiles::extension)
                ?: SheetFiles.extensionForMime(type ?: withContext(Dispatchers.IO) { context.contentResolver.getType(uri) })
                ?: return null
            val title = display?.substringBeforeLast('.')?.takeIf { it.isNotBlank() } ?: "Spreadsheet"
            val folder = File(context.cacheDir, "sheets-open/${System.nanoTime()}")
            try {
                val picked = withContext(Dispatchers.IO) {
                    folder.mkdirs()
                    val target = File(folder, DocumentStore.sanitized(title, extension) + "." + extension)
                    val input = context.contentResolver.openInputStream(uri) ?: return@withContext null
                    input.use { stream ->
                        target.outputStream().use { out ->
                            val buffer = ByteArray(64 * 1024)
                            var total = 0L
                            while (true) {
                                val n = stream.read(buffer)
                                if (n < 0) break
                                total += n
                                if (total > MAX_SIZE) throw IOException("too large")
                                out.write(buffer, 0, n)
                            }
                        }
                    }
                    target
                } ?: return null
                val bytes = withContext(Dispatchers.IO) { picked.readBytes() }
                if (asWorkbook && SheetFiles.isText(picked.name)) {
                    val workbook = SheetsEngine.open(picked.name, bytes).use { it.save("xlsx").bytes }
                    return withContext(Dispatchers.IO) { OfficeEnvironment.store(context).create(picked.nameWithoutExtension, workbook, "xlsx") }
                }
                SheetsEngine.open(picked.name, bytes).close()
                return withContext(Dispatchers.IO) { OfficeEnvironment.store(context).importChecked(picked, extension) }
            } finally {
                // Also when the import is cancelled (the trampoline left mid-copy): withContext alone wouldn't run then.
                withContext(NonCancellable + Dispatchers.IO) { folder.deleteRecursively() }
            }
        }

        /**
         * Whether [uri] is served by one of Senko's own providers (its FileProvider exposes app-private
         * folders): another app could otherwise make Senko import its own private files into Documents.
         */
        fun isOwnProvider(context: Context, uri: Uri): Boolean {
            // Both the authority (user info stripped) and the parsed host must be someone else's.
            val resolve = { host: String -> context.packageManager.resolveContentProvider(host, 0)?.packageName }
            return SheetFiles.isOwnAuthority(uri.authority, context.packageName, resolve) ||
                SheetFiles.isOwnAuthority(uri.host, context.packageName, resolve)
        }

        private fun describe(context: Context, uri: Uri): Pair<String?, Long?> = runCatching {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                if (!cursor.moveToFirst()) return@use null
                val name = if (cursor.isNull(0)) null else cursor.getString(0)
                val size = if (cursor.isNull(1)) null else cursor.getLong(1)
                name to size
            }
        }.getOrNull() ?: (uri.lastPathSegment to null)
    }
}
