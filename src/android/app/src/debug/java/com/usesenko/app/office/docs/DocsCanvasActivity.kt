package com.usesenko.app.office.docs

import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.CompositionLocalProvider
import com.usesenko.app.office.docs.editor.DocsCanvasSession
import com.usesenko.app.office.editor.officeFormatPalette
import com.usesenko.app.office.editor.LocalOfficeChromeDark
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.office.editor.OfficeEditorScreen
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File

/**
 * The WordCraft editor prototype (D2b, debug builds only; iOS: DocsPrototypeScreen): today's Docs editor screen
 * ([OfficeEditorScreen], unchanged) with the WordCraft canvas in place of the text, following the system's dark mode.
 * `adb shell am start -n com.usesenko.app/.office.docs.DocsCanvasActivity --es path <a .docx the app can read>`.
 *
 * The Docs model still reads the file (a private copy, so the original is never written by it) for what its chrome
 * asks of it, such as the styles gallery; it never sees an edit, so it never saves.
 */
class DocsCanvasActivity : ComponentActivity() {
    val session = DocsCanvasSession()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val source = intent.getStringExtra(EXTRA_PATH)?.let(::File)
        if (source == null || !source.canRead()) {
            finish()
            return
        }
        val folder = File(cacheDir, "docs-wordcraft-prototype").apply { deleteRecursively(); mkdirs() }
        val copy = File(folder, source.name).also { source.copyTo(it, overwrite = true) }
        session.open(source.name, copy.readBytes())
        setContent {
            val dark = isSystemInDarkTheme()
            SenkoTheme(darkTheme = dark) {
                CompositionLocalProvider(
                    LocalOfficeChromeDark provides dark,
                    LocalOfficeFormatPalette provides officeFormatPalette(),
                ) {
                    OfficeEditorScreen(copy, onFileChanged = {}, wordcraft = session) { finish() }
                }
            }
        }
    }

    override fun onDestroy() {
        if (isFinishing) session.close()
        super.onDestroy()
    }

    companion object {
        const val EXTRA_PATH = "path"

        fun intent(context: Context, file: File): Intent =
            Intent(context, DocsCanvasActivity::class.java).putExtra(EXTRA_PATH, file.path)
    }
}
