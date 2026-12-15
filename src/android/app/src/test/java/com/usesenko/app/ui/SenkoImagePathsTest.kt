package com.usesenko.app.ui

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SenkoImagePathsTest {
    @Test fun plainPathLandsUnderTheAppRoot() {
        assertEquals("/var/senko/attachments/foo.jpg", SenkoImagePaths.guestPath("senko://attachments/foo.jpg"))
    }

    @Test fun percentEscapesDecode() {
        assertEquals("/var/senko/attachments/a b.png", SenkoImagePaths.guestPath("senko://attachments/a%20b.png"))
    }

    @Test fun plusStaysAPlus() {
        assertEquals("/var/senko/attachments/a+b.png", SenkoImagePaths.guestPath("senko://attachments/a+b.png"))
        assertEquals("/var/senko/attachments/a+b.png", SenkoImagePaths.guestPath("senko://attachments/a%2Bb.png"))
    }

    @Test fun nonAsciiResolvesRawAndEncoded() {
        assertEquals("/var/senko/图片/猫.png", SenkoImagePaths.guestPath("senko://图片/猫.png"))
        assertEquals("/var/senko/猫.png", SenkoImagePaths.guestPath("senko://%E7%8C%AB.png"))
    }

    @Test fun queryIsDropped() {
        assertEquals("/var/senko/a.png", SenkoImagePaths.guestPath("senko://a.png?width=2&x=%20"))
    }

    @Test fun malformedEscapeFallsBackToTheRawPath() {
        assertEquals("/var/senko/100%.png", SenkoImagePaths.guestPath("senko://100%.png"))
        assertEquals("/var/senko/a%zzb+c.png", SenkoImagePaths.guestPath("senko://a%zzb+c.png"))
    }

    @Test fun mimeTypeFollowsTheLowercaseExtension() {
        val expected = mapOf("a.JPG" to "image/jpeg", "a.jpeg" to "image/jpeg", "a.png" to "image/png", "a.GIF" to "image/gif",
            "a.webp" to "image/webp", "a.bmp" to "image/bmp", "a.svg" to "image/svg+xml", "/var/x.y/a.PnG" to "image/png")
        expected.forEach { (path, type) -> assertEquals(path, type, SenkoImagePaths.mimeType(path)) }
        assertNull(SenkoImagePaths.mimeType("a.txt"))
        assertNull(SenkoImagePaths.mimeType("noextension"))
    }

    @Test fun keyCarriesTheFilesMtime() {
        val file = Files.createTempFile("senko-image", ".png").toFile()
        try {
            file.setLastModified(1_700_000_000_000)
            val seen = mutableListOf<String>()
            val key = SenkoImagePaths.cacheKey("senko://a%20b.png") { seen += it; file }
            assertEquals("senko://a%20b.png?mt=${file.lastModified()}", key)
            assertEquals(listOf("/var/senko/a b.png"), seen)
        } finally { file.delete() }
    }

    @Test fun anUnresolvedOrMissingFileKeysAtMtimeZero() {
        assertEquals("senko://a.png?mt=0", SenkoImagePaths.cacheKey("senko://a.png") { null })
        assertEquals("senko://a.png?mt=0", SenkoImagePaths.cacheKey("senko://a.png") { File("/does/not/exist") })
    }

    @Test fun aFailedStatKeysAtMtimeZero() {
        assertEquals("senko://a.png?mt=0", SenkoImagePaths.cacheKey("senko://a.png") { throw SecurityException() })
    }

    @Test fun otherDataHasNoKey() {
        assertNull(SenkoImagePaths.cacheKey("https://example.com/a.png") { error("must not stat") })
    }
}
