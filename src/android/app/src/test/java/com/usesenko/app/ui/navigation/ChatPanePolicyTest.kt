package com.usesenko.app.ui.navigation

import org.junit.Assert.assertEquals
import org.junit.Test

class ChatPanePolicyTest {
    @Test fun defaultWidthUsesWindowProportionWithinTheReadableBand() {
        assertEquals(280f, ChatPanePolicy.width(840f), 0f)
        assertEquals(336f, ChatPanePolicy.width(1200f), 0f)
        assertEquals(500f, ChatPanePolicy.width(2000f), 0f)
    }
    @Test fun restoredWidthsAreClampedAndReserveRoomForChat() {
        assertEquals(280f, ChatPanePolicy.width(840f, 100f), 0f)
        assertEquals(460f, ChatPanePolicy.width(840f, 900f), 0f)
        assertEquals(400f, ChatPanePolicy.width(1000f, 400f), 0f)
    }
    @Test fun corruptAndNonfiniteValuesFallBackToASafeWidth() {
        listOf(Float.NaN, Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY).forEach {
            assertEquals(336f, ChatPanePolicy.width(1200f, it), 0f)
            assertEquals(280f, ChatPanePolicy.width(it), 0f)
        }
        assertEquals(280f, ChatPanePolicy.width(-1f), 0f)
    }
}
