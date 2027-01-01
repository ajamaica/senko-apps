package com.usesenko.app.office.shell

import android.content.Context
import android.graphics.pdf.PdfRenderer
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/** Print in the Office editors: a finished PDF handed to the system's print dialog. */
object OfficePrint {
    /**
     * Hands [pdf] to the system's print dialog (PrintManager) as [title]: the pages as they are, no relayout. When the
     * print job is done with it (printed, cancelled or failed), the PDF and its export folder are deleted: nothing else
     * reads them (R5c review M2).
     */
    fun print(context: Context, pdf: File, title: String) {
        val manager = context.getSystemService(Context.PRINT_SERVICE) as PrintManager
        manager.print(title, PdfPrintAdapter(pdf), null)
    }

    /** Prints a finished PDF: its page count for the dialog, then its bytes as they are. */
    private class PdfPrintAdapter(private val pdf: File) : PrintDocumentAdapter() {
        private val executor = Executors.newSingleThreadExecutor()
        private var pages = PrintDocumentInfo.PAGE_COUNT_UNKNOWN

        override fun onLayout(
            oldAttributes: PrintAttributes?, newAttributes: PrintAttributes?, cancellationSignal: CancellationSignal?,
            callback: LayoutResultCallback?, extras: Bundle?,
        ) {
            executor.execute {
                if (cancellationSignal?.isCanceled == true) {
                    callback?.onLayoutCancelled()
                    return@execute
                }
                try {
                    ParcelFileDescriptor.open(pdf, ParcelFileDescriptor.MODE_READ_ONLY).use { fd -> PdfRenderer(fd).use { pages = it.pageCount } }
                    val info = PrintDocumentInfo.Builder(pdf.name).setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT).setPageCount(pages).build()
                    if (cancellationSignal?.isCanceled == true) callback?.onLayoutCancelled() else callback?.onLayoutFinished(info, oldAttributes != newAttributes)
                } catch (e: Exception) {
                    callback?.onLayoutFailed(e.message)
                }
            }
        }

        override fun onWrite(pages: Array<out PageRange>?, destination: ParcelFileDescriptor?, cancellationSignal: CancellationSignal?, callback: WriteResultCallback?) {
            executor.execute {
                try {
                    val target = requireNotNull(destination)
                    ParcelFileDescriptor.dup(target.fileDescriptor).use { copy ->
                        FileOutputStream(copy.fileDescriptor).use { out ->
                            pdf.inputStream().use { input ->
                                val block = ByteArray(64 * 1024)
                                while (true) {
                                    if (cancellationSignal?.isCanceled == true) {
                                        callback?.onWriteCancelled()
                                        return@execute
                                    }
                                    val n = input.read(block)
                                    if (n < 0) break
                                    out.write(block, 0, n)
                                }
                            }
                        }
                    }
                    // Every page is written: the spooler picks the pages the user asked for.
                    callback?.onWriteFinished(if (this.pages > 0) arrayOf(PageRange(0, this.pages - 1)) else arrayOf(PageRange.ALL_PAGES))
                } catch (e: Exception) {
                    if (cancellationSignal?.isCanceled == true) callback?.onWriteCancelled() else callback?.onWriteFailed(e.message)
                }
            }
        }

        override fun onFinish() {
            executor.execute { runCatching { pdf.parentFile?.deleteRecursively() } }
            executor.shutdown()
        }
    }
}
