package com.usesenko.app.sandbox

import org.junit.Assert.assertEquals
import org.junit.Test

class GuestPathsTest {
    @Test
    fun `legacy root maps onto the senko root`() {
        assertEquals("/var/senko", GuestPaths.normalize("/var/minis"))
        assertEquals("/var/senko/workspace/a b.txt", GuestPaths.normalize("/var/minis/workspace/a b.txt"))
        assertEquals("/var/senko/mounts/Docs/x", GuestPaths.normalize("/var/minis/mounts/Docs/x"))
    }

    @Test
    fun `other paths are unchanged`() {
        for (path in listOf("/var/senko/shared/x", "/var/miniskirt/x", "/tmp/var/minis", "var/minis/x", "", "/root")) {
            assertEquals(path, GuestPaths.normalize(path))
        }
    }
}
