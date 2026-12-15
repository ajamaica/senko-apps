package com.usesenko.app.ui.chat.core

/**
 * Target of the chat's "scroll up" button, which walks back one USER turn
 * per tap (iOS `scrollToPreviousUserTurn`, dcdec3c5).
 *
 * Extracted from ChatScreen's handler as a pure rule so slice B can call it;
 * ChatScreen still carries its inline copy until then. Rules:
 *  - the first tap lands on the user message of the turn at the top of the
 *    viewport (the nearest user message at or above the top row);
 *  - once a walk started ([lastJumpedUserId] set), each tap steps one turn
 *    further back from where the last tap landed (the viewport cannot be
 *    trusted: the list clamps at its end and top-aligned landings anchor on
 *    a newer row);
 *  - turns already fully visible are skipped, so a tap is never a no-op;
 *  - the first turn is a floor.
 */
internal object UserTurnWalk {

    /** Minimal view of a chat message. */
    data class Turn(val id: String, val isUser: Boolean)

    /**
     * Message id inside a row key: the segment between the first and second
     * colon (`mdblock:<id>:text_<id>_0:1` → `<id>`).
     */
    fun messageIdOfKey(key: String?): String? = key?.split(':')?.getOrNull(1)?.takeIf { it.isNotEmpty() }

    /**
     * @param messages the loaded (possibly tail-windowed) conversation, oldest first.
     * @param topRowKey key of the row at the visual top of the viewport.
     * @param fullyVisibleUserIds user messages whose bubble is entirely on screen.
     * @return the user message to scroll to, or null when there are no user turns.
     */
    fun target(
        messages: List<Turn>,
        topRowKey: String?,
        lastJumpedUserId: String?,
        fullyVisibleUserIds: Set<String> = emptySet(),
    ): String? {
        val users = messages.filter { it.isUser }.map { it.id }
        if (users.isEmpty()) return null
        // A top row from an unloaded message means we are at the window's
        // start: anchor on the oldest loaded message.
        val topIndex = messageIdOfKey(topRowKey)
            ?.let { id -> messages.indexOfFirst { it.id == id } }
            ?.takeIf { it >= 0 } ?: 0
        val anchor = messages.subList(0, topIndex + 1).lastOrNull { it.isUser }?.id ?: users.first()
        val from = lastJumpedUserId?.takeIf { it in users } ?: anchor
        val at = users.indexOf(from)
        var pick = if (from == lastJumpedUserId && at > 0) at - 1 else at
        while (pick > 0 && users[pick] in fullyVisibleUserIds) pick--
        return users[pick]
    }
}
