package com.usesenko.app.ui.chat.blocks.contact

/** One button on the contact card, in contract order. */
enum class ContactButton { CALL, EMAIL, DIRECTIONS, WEBSITE }

/** Display logic of the contact card, kept free of Compose so it is JVM-testable (iOS: ContactCardModel). */
object ContactCardModel {
    /** Buttons with the URL each opens; only those whose data exists. */
    fun buttons(block: ContactBlock): List<Pair<ContactButton, String>> = listOfNotNull(
        block.dialUrl?.let { ContactButton.CALL to it },
        block.mailtoUrl?.let { ContactButton.EMAIL to it },
        block.mapsUrl?.let { ContactButton.DIRECTIONS to it },
        block.url?.let { ContactButton.WEBSITE to it },
    )

    /** 12 vertical padding + 44 header, address 36 (two lines), hours 18, buttons 40, error 16. */
    fun cardHeightDp(block: ContactBlock): Int {
        var h = 12 + 44
        if (block.address != null) h += 36
        if (block.hours != null) h += 18
        if (buttons(block).isNotEmpty()) h += 40 + 16
        return h
    }
}
