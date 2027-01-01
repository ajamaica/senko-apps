package com.usesenko.app.decks

import com.usesenko.app.ui.components.SenkoNavigationBar
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.IosShare
import androidx.compose.material.icons.outlined.Print
import androidx.compose.material.icons.outlined.Remove
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

import android.content.Context
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.usesenko.app.R
import java.io.File
import java.io.FileOutputStream
import org.json.JSONArray
import org.json.JSONObject

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DeckExportOptions(model: DeckModel) {
    var format by rememberSaveable { mutableStateOf("pptx") }; var layout by rememberSaveable { mutableStateOf("slides") }
    var scope by rememberSaveable { mutableStateOf("all") }; var perPage by rememberSaveable { mutableIntStateOf(6) }
    var dpi by rememberSaveable { mutableIntStateOf(144) }; var pixels by rememberSaveable { mutableIntStateOf(1920) }
    var hidden by rememberSaveable { mutableStateOf(false) }; var searchable by rememberSaveable { mutableStateOf(true) }; var frame by rememberSaveable { mutableStateOf(true) }
    val slides = model.state.optJSONObject("document")?.optJSONArray("slides").objects()
    val count = slides.size.coerceAtLeast(1)
    var first by rememberSaveable { mutableIntStateOf(1) }; var last by rememberSaveable { mutableIntStateOf(count) }; var paper by rememberSaveable { mutableStateOf("letter") }
    val image = format in listOf("png","jpeg")
    fun indices(): JSONArray? = when(scope) {
        "current" -> JSONArray().put(model.state.optJSONObject("document")?.optJSONObject("selection")?.optInt("slide") ?: 0)
        "range" -> JSONArray((first-1 until last.coerceAtLeast(first)).filter { hidden || (it in slides.indices && !slides[it].optBoolean("hidden")) })
        else -> null
    }
    fun pdf(): JSONObject = JSONObject().put("layout",JSONObject().put("kind",layout).also { if(layout == "handouts") it.put("per_page",perPage) }).put("dpi",dpi).put("includeHidden",hidden).put("textLayer",searchable).put("frameSlides",frame).put("paper",JSONArray(if(paper == "a4") listOf(595.28,841.89) else listOf(612,792))).also { indices()?.let { array -> it.put("slides",array) } }
    fun options(): JSONObject = if(format == "pdf") pdf() else if(image) JSONObject().put("maxSide",pixels).put("includeHidden",hidden).also { o -> val array = indices(); if(scope == "current") o.put("slide",array!!.getInt(0)) else if(array != null) o.put("slides",array) else o.put("all",true) } else JSONObject()
    DeckDialog(onDismissRequest = { if(!model.busy) model.exportOptions = false },properties = DialogProperties(usePlatformDefaultWidth = false)) {
        // style: exception (System alerts, menus and lists: the export dialog's own bar, not the presentation's)
        Surface(Modifier.fillMaxSize()) { Scaffold(topBar = { SenkoNavigationBar(title = { Text(stringResource(R.string.deck_export)) },navigationIcon = { SenkoCloseButton({ model.exportOptions = false },Modifier.padding(start = SenkoSpace.s4),enabled = !model.busy,description = stringResource(R.string.office_close)) }) }) { padding ->
            Column(Modifier.fillMaxSize().padding(padding).verticalScroll(rememberScrollState()).padding(SenkoSpace.s24),verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                val formatNames = mapOf("potx" to stringResource(R.string.deck_export_potx),"ppsx" to stringResource(R.string.deck_export_ppsx),"deckcraft" to stringResource(R.string.deck_export_deckcraft),"outline" to stringResource(R.string.deck_export_outline))
                DeckChoice(stringResource(R.string.deck_export_format),format,listOf("pptx","potx","ppsx","deckcraft","pdf","png","jpeg","outline").map { (formatNames[it] ?: it.uppercase()) to it }) { format = it }
                if(format == "pdf" || image) {
                    DeckChoice(stringResource(R.string.deck_export_slides),scope,listOf(stringResource(R.string.deck_all_slides) to "all",stringResource(R.string.deck_export_current_slide) to "current",stringResource(R.string.deck_export_range) to "range")) { scope = it }
                    if(scope == "range") { DeckNumber(R.string.deck_export_first_slide,first,1,count) { first = it }; DeckNumber(R.string.deck_export_last_slide,last,first,count.coerceAtLeast(first)) { last = it } }
                    if(scope != "current") DeckSwitch(stringResource(R.string.deck_export_include_hidden),hidden) { hidden = it }
                }
                if(format == "pdf") {
                    DeckChoice(stringResource(R.string.deck_export_layout),layout,listOf(stringResource(R.string.deck_export_slides) to "slides",stringResource(R.string.deck_speaker_notes) to "notes",stringResource(R.string.deck_export_handouts) to "handouts")) { layout = it }
                    if(layout == "handouts") DeckChoice(stringResource(R.string.deck_export_per_page),perPage.toString(),listOf(1,2,3,4,6,9).map { it.toString() to it.toString() }) { perPage = it.toInt() }
                    if(layout != "slides") { DeckChoice(stringResource(R.string.deck_export_paper),paper,listOf(stringResource(R.string.deck_export_us_letter) to "letter","A4" to "a4")) { paper = it }; DeckSwitch(stringResource(R.string.deck_export_frame),frame) { frame = it } }
                    DeckNumber(R.string.deck_export_resolution,dpi,36,300,12) { dpi = it }; DeckSwitch(stringResource(R.string.deck_export_searchable),searchable) { searchable = it }
                }
                if(image) { DeckNumber(R.string.deck_export_longest_edge,pixels,64,4096,64) { pixels = it }; if(scope != "current") Text(stringResource(R.string.deck_export_zip_note),style = SenkoType.footnote) }
                model.error?.let { Text(slidesMessage(it),color = MaterialTheme.colorScheme.error,style = SenkoType.body) }
                SenkoActionButton(stringResource(R.string.deck_export_action),Icons.Outlined.IosShare,{ model.export(format,options()) },SenkoActionKind.Primary,enabled = !model.busy)
                SenkoActionButton(stringResource(R.string.deck_export_print),Icons.Outlined.Print,{ model.export("pdf",pdf(),"print") },SenkoActionKind.Secondary,enabled = !model.busy)
            }
        } }
    }
}
/** A label and the system switch (system chrome stays). */
@Composable internal fun DeckSwitch(label: String, checked: Boolean, change: (Boolean) -> Unit) { Row(Modifier.fillMaxWidth(),verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) { Text(label,Modifier.weight(1f),style = SenkoType.body); Switch(checked,change) } }
/** A stepper; [label] is a string resource whose `%1$d` is the value ("Grid spacing: %1$d pt"). */
@Composable internal fun DeckNumber(@androidx.annotation.StringRes label: Int, value: Int, minimum: Int, maximum: Int, step: Int = 1, change: (Int) -> Unit) {
    Row(Modifier.fillMaxWidth(),verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Text(stringResource(label,value),Modifier.weight(1f),style = SenkoType.body)
        SenkoIconButton(Icons.Outlined.Remove,stringResource(R.string.deck_cat_minus_sign),{ change((value-step).coerceAtLeast(minimum)) },selected = null,enabled = value>minimum)
        SenkoIconButton(Icons.Outlined.Add,stringResource(R.string.deck_cat_plus_sign),{ change((value+step).coerceAtMost(maximum)) },selected = null,enabled = value<maximum)
    }
}
internal fun deckPrint(context: Context, file: File, title: String) {
    val manager = context.getSystemService(Context.PRINT_SERVICE) as PrintManager
    manager.print(title, object : PrintDocumentAdapter() {
        private val executor = java.util.concurrent.Executors.newSingleThreadExecutor()
        private var pageCount = PrintDocumentInfo.PAGE_COUNT_UNKNOWN
        override fun onLayout(oldAttributes: PrintAttributes?, newAttributes: PrintAttributes?, cancellationSignal: CancellationSignal?, callback: LayoutResultCallback?, extras: android.os.Bundle?) {
            executor.execute {
                if (cancellationSignal?.isCanceled == true) { callback?.onLayoutCancelled(); return@execute }
                try {
                    android.graphics.pdf.PdfRenderer(ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)).use { pageCount = it.pageCount }
                    if (cancellationSignal?.isCanceled == true) callback?.onLayoutCancelled()
                    else callback?.onLayoutFinished(PrintDocumentInfo.Builder(file.name).setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT).setPageCount(pageCount).build(), oldAttributes != newAttributes)
                } catch (e: Exception) { callback?.onLayoutFailed(e.message) }
            }
        }
        override fun onWrite(pages: Array<out PageRange>?, destination: ParcelFileDescriptor?, cancellationSignal: CancellationSignal?, callback: WriteResultCallback?) {
            executor.execute {
                try {
                    requireNotNull(destination)
                    ParcelFileDescriptor.dup(destination.fileDescriptor).use { copy ->
                        FileOutputStream(copy.fileDescriptor).use { output -> file.inputStream().use { input ->
                            val block = ByteArray(65536)
                            while (true) {
                                if (cancellationSignal?.isCanceled == true) { callback?.onWriteCancelled(); return@execute }
                                val count = input.read(block); if (count < 0) break
                                output.write(block, 0, count)
                            }
                        } }
                    }
                    // Report the complete PDF range so the spooler maps the user's selection correctly.
                    callback?.onWriteFinished(if (pageCount > 0) arrayOf(PageRange(0, pageCount - 1)) else arrayOf(PageRange.ALL_PAGES))
                } catch (e: Exception) { if (cancellationSignal?.isCanceled == true) callback?.onWriteCancelled() else callback?.onWriteFailed(e.message) }
            }
        }
        override fun onFinish() { executor.shutdownNow() }
    }, null)
}
