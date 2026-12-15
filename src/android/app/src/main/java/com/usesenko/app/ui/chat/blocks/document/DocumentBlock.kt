package com.usesenko.app.ui.chat.blocks.document

import com.usesenko.app.office.core.DocsCard

/**
 * Parsed ```document block: a Word document in the Documents folder. Emitted by `senko-docs`
 * (its `card` field) and pasted by the model, so it is untrusted text. Contract and parsing
 * rules: src/shared/blocks/document/README.md (shared parser [DocsCard.parse]). iOS mirror: DocumentBlock.swift.
 */
data class DocumentBlock(val path: String, val title: String, val preview: String?, val words: Int?) {
    /** `senko://shared/Documents/` + the percent-encoded file name: what Open hands to the chat. */
    val link: String get() = DocsCard.Card(path, title, preview, words).link

    companion object {
        const val MAX_BYTES = 4096

        fun parse(body: String): DocumentBlock? {
            if (body.toByteArray(Charsets.UTF_8).size > MAX_BYTES) return null
            val card = DocsCard.parse(body) ?: return null
            return DocumentBlock(card.path, card.title, card.preview, card.words)
        }
    }
}
