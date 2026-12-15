package com.usesenko.app.ui.chat.core

/**
 * What an unsaved chat's id encodes. Drafts look like
 * `__new__<uuid>[__grp__<groupId>][__fld__<folderId>]` (markers in either
 * order): the group comes from a long-press on the New Chat button, the
 * folder from a folder card's "New Chat in Group".
 */
internal data class DraftSessionKey(
    val isDraft: Boolean,
    val groupId: String?,
    val folderId: String?,
) {
    companion object {
        const val DRAFT_PREFIX = "__new__"
        private const val GROUP_MARK = "__grp__"
        private const val FOLDER_MARK = "__fld__"

        fun parse(sessionId: String): DraftSessionKey = DraftSessionKey(
            isDraft = sessionId.startsWith(DRAFT_PREFIX),
            groupId = segmentAfter(sessionId, GROUP_MARK, FOLDER_MARK),
            folderId = segmentAfter(sessionId, FOLDER_MARK, GROUP_MARK),
        )

        /** Text after [mark] up to [other] (or the end); null when absent or empty. */
        private fun segmentAfter(id: String, mark: String, other: String): String? =
            id.substringAfter(mark, "").substringBefore(other).ifEmpty { null }
    }
}
