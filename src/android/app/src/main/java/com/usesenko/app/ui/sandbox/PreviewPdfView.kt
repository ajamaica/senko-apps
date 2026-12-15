package com.usesenko.app.ui.sandbox

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import kotlinx.coroutines.*

@Composable
internal fun PreviewPdfView(item: FileItem, open: () -> Unit) {
    var document by remember(item.file) { mutableStateOf<PreviewPdf?>(null) }
    var failure by remember(item.file) { mutableStateOf<String?>(null) }
    LaunchedEffect(item.file) {
        var owner: PreviewPdf? = null
        try {
            document = withContext(Dispatchers.IO) { PreviewPdf(item.file).also { owner = it } }
            awaitCancellation()
        } catch (cancel: CancellationException) { throw cancel }
        catch (error: Exception) { failure = error.localizedMessage.orEmpty() }
        finally { withContext(NonCancellable + Dispatchers.IO) { owner?.close() } }
    }
    val pdf = document
    when {
        failure != null -> PreviewFallback(item, stringResource(R.string.filepreview_pdf_render_failed, failure!!), open)
        pdf == null -> PreviewMessage(stringResource(R.string.filepreview_loading_pdf))
        pdf.pages == 0 -> PreviewFallback(item, stringResource(R.string.filepreview_pdf_empty), open)
        else -> LazyColumn(Modifier.fillMaxSize().testTag("preview.pdf"), contentPadding = PaddingValues(8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            items(pdf.pages) { index ->
                Box(Modifier.fillMaxWidth().heightIn(min = 200.dp)) {
                    PreviewLoaded(pdf to index, { pdf.render(index) }, errorContent = { error ->
                        PreviewFallback(item, stringResource(R.string.filepreview_pdf_render_failed, error.localizedMessage.orEmpty()), open)
                    }) { bitmap ->
                        Image(bitmap.asImageBitmap(), stringResource(R.string.filepreview_page_n, index + 1),
                            Modifier.fillMaxWidth().testTag("preview.page.$index"), contentScale = ContentScale.FillWidth)
                    }
                }
            }
        }
    }
}
