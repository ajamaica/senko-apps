package com.usesenko.app.ui.preview

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SenkoPageFilesTest {
    @Test fun servedFoldersMapToGuestPaths() {
        assertEquals("/var/senko/workspace/game/sprite.png", SenkoPageFiles.guestPath("workspace", "/game/sprite.png"))
        assertEquals("/var/senko/attachments/My Photo.jpg", SenkoPageFiles.guestPath("attachments", "/My Photo.jpg"))
        assertEquals("/var/senko/shared/a/b.css", SenkoPageFiles.guestPath("shared", "//a//b.css"))
    }

    @Test fun otherFoldersAndEscapesAreRefused() {
        assertNull(SenkoPageFiles.guestPath("memory", "/GLOBAL.md"))
        assertNull(SenkoPageFiles.guestPath("skills", "/x/SKILL.md"))
        assertNull(SenkoPageFiles.guestPath(null, "/x"))
        assertNull(SenkoPageFiles.guestPath("shared", "/../memory/GLOBAL.md"))
        assertNull(SenkoPageFiles.guestPath("workspace", "/a/./b"))
        assertNull(SenkoPageFiles.guestPath("workspace", "/a\\..\\b"))
        assertNull(SenkoPageFiles.guestPath("workspace", "/"))
        assertNull(SenkoPageFiles.guestPath("workspace", null))
    }
}
