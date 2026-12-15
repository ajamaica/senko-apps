package com.usesenko.app.suggestions

import org.junit.Assert.assertEquals
import org.junit.Test

class SuggestionLinkTest {
    @Test fun briefLinkHasOnlyKindAndTime() {
        assertEquals("senko://action/suggestion?kind=tomorrow-brief&at=1234",
            SuggestionLink.uri(PlannedSuggestion(SuggestionKind.TOMORROW_BRIEF, 1234L, eventCount = 3)))
    }

    @Test fun taskAndSessionAreIncludedWhenPresent() {
        assertEquals("senko://action/suggestion?kind=make-routine&task=agenda&at=99",
            SuggestionLink.uri(PlannedSuggestion(SuggestionKind.MAKE_ROUTINE, 99L, taskId = "agenda")))
        assertEquals("senko://action/suggestion?kind=pick-up&session=s-1&at=7",
            SuggestionLink.uri(PlannedSuggestion(SuggestionKind.PICK_UP, 7L, sessionId = "s-1")))
    }

    @Test fun valuesArePercentEncoded() {
        assertEquals("senko://action/suggestion?kind=pick-up&session=a%20b%26c%3Dd%2Fé&at=1".replace("é", "%C3%A9"),
            SuggestionLink.uri(PlannedSuggestion(SuggestionKind.PICK_UP, 1L, sessionId = "a b&c=d/é")))
    }
}
