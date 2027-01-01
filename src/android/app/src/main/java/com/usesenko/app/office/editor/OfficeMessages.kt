package com.usesenko.app.office.editor

import android.content.Context
import com.usesenko.app.R
import com.usesenko.app.office.ui.OfficeDocumentsModel

/**
 * The models' messages in the user's language. The models (JVM-tested, no
 * Context) report fixed English texts; the screens show them through here.
 * A message that isn't one of them (a system error's own text) passes through.
 */
object OfficeMessages {
    fun display(context: Context, message: String): String {
        val id = when (message) {
            OfficeEditorModel.PICTURE_UNREADABLE -> R.string.office_error_picture_unreadable
            OfficeEditorModel.SAVE_FIRST_MESSAGE -> R.string.office_error_save_first_rename
            OfficeEditorModel.RENAME_FAILED_MESSAGE -> R.string.office_error_rename_failed
            OfficeEditorModel.SAVE_FAILED_MESSAGE -> R.string.office_error_save_version_failed
            OfficeEditorModel.SAVE_FIRST_SHARE_MESSAGE -> R.string.office_error_save_first_share
            OfficeEditorModel.SAVE_FIRST_COPY_MESSAGE -> R.string.office_error_save_first_copy
            OfficeEditorModel.COPY_FAILED_MESSAGE -> R.string.sheets_error_copy
            OfficeEditorModel.DELETE_FAILED_MESSAGE -> R.string.office_error_delete_failed
            OfficeEditorModel.ASK_BUSY_MESSAGE -> R.string.office_ask_busy
            OfficeDocumentsModel.UNSUPPORTED_MESSAGE -> R.string.office_error_unsupported
            OfficeDocumentsModel.GENERIC_MESSAGE -> R.string.office_error_generic
            OfficeDocumentsModel.NOT_WORD_MESSAGE -> R.string.office_error_not_word
            else ->
                return if (message.startsWith(OfficeEditorModel.EXPORT_FAILED_PREFIX)) {
                    context.getString(R.string.office_error_export_failed, message.removePrefix(OfficeEditorModel.EXPORT_FAILED_PREFIX))
                } else message
        }
        return context.getString(id)
    }
}
