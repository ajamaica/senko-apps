package com.usesenko.app.ui.chat

import android.net.Uri
import java.util.UUID

/** A picked item keeps its identity when the composer copies or updates it. */
data class InputAttachment(
    val id: String = UUID.randomUUID().toString(),
    val fileName: String,
    val uri: Uri,
    val mimeType: String,
    val kind: Kind,
) {
    enum class Kind {
        IMAGE,
        DOCUMENT,
    }

    /** The picker category controls presentation, even for an unusual MIME type. */
    val isImage: Boolean
        get() = when (kind) {
            Kind.IMAGE -> true
            Kind.DOCUMENT -> false
        }
}
