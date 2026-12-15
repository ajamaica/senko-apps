package com.usesenko.app.ui.sessions

import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import com.usesenko.app.R

/**
 * How a document chat looks in the sessions list: its app's icon and name. Unknown kinds read as Docs. Code's case is
 * not behind CodeFeature: it is display only, so a Code chat never reads as a Docs one.
 */
object DocumentSessionRow {
    @DrawableRes
    fun icon(kind: String): Int = when (kind) {
        "sheets" -> R.drawable.home_sheet
        "slides" -> R.drawable.home_slides
        "photos" -> R.drawable.home_photo
        "videos" -> R.drawable.home_video
        "code" -> R.drawable.home_code
        "browser" -> R.drawable.home_browser
        else -> R.drawable.home_doc
    }

    @StringRes
    fun appNameRes(kind: String): Int = when (kind) {
        "sheets" -> R.string.document_app_sheets
        "slides" -> R.string.document_app_slides
        "photos" -> R.string.document_app_photos
        "videos" -> R.string.document_app_videos
        "code" -> R.string.code_title
        "browser" -> R.string.document_app_browser
        else -> R.string.document_app_docs
    }
}
