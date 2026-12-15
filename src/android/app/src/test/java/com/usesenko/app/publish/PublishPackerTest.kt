package com.usesenko.app.publish

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.file.Files

class PublishPackerTest {
    @get:Rule val temporary = TemporaryFolder()

    private fun refusal(block: () -> Unit): PublishException {
        try { block() } catch (e: PublishException) { return e }
        fail("Expected a refusal"); throw AssertionError()
    }

    private fun pack(folder: File, fallbackName: String = folder.name, name: String? = null, beforeRead: (String) -> Unit = {}) =
        PublishPacker.pack(NioPublishDirectory.open(folder)!!, fallbackName, name, beforeRead)

    private fun app(vararg files: Pair<String, String>): File {
        val folder = temporary.newFolder()
        for ((path, text) in files) File(folder, path).apply { parentFile!!.mkdirs(); writeText(text) }
        return folder
    }

    @Test fun everySharedFolderPacksAsExpected() {
        val expected = PublishFixtures.expectedPacks
        assertEquals(5, expected.length())
        for (name in expected.keys()) {
            val want = expected.getJSONObject(name)
            if (want.has("error")) {
                assertEquals(name, want.getString("error"), refusal { pack(PublishFixtures.pack(name)) }.code)
                continue
            }
            val packed = pack(PublishFixtures.pack(name))
            fun list(key: String) = want.getJSONArray(key).let { array -> (0 until array.length()).map(array::getString) }
            assertEquals(name, list("files"), packed.files.map { it.path })
            assertEquals(name, list("skipped"), packed.skipped)
            assertEquals(name, want.getLong("bytes"), packed.bytes)
            assertEquals(name, want.getLong("bytes"), packed.files.sumOf { it.data.size.toLong() })
            assertEquals(name, want.getString("name"), packed.name)
        }
    }

    @Test fun aLinkIsNeverReadWhateverItPointsAt() {
        val secret = temporary.newFile("secret.txt").apply { writeText("private") }
        val outside = temporary.newFolder("outside").also { File(it, "notes.txt").writeText("private") }
        val folder = app("index.html" to "<p>hi</p>")
        Files.createSymbolicLink(File(folder, "file-link.txt").toPath(), secret.toPath())
        Files.createSymbolicLink(File(folder, "folder-link").toPath(), outside.toPath())

        val packed = pack(folder)

        assertEquals(listOf("index.html"), packed.files.map { it.path })
        assertEquals(listOf("file-link.txt", "folder-link"), packed.skipped)
        assertFalse(packed.files.any { String(it.data).contains("private") })
    }

    @Test fun aFileRewrittenWhileItIsPackedIsFolderChanged() {
        val folder = app("index.html" to "<p>hi</p>", "app.js" to "let a = 1")
        val failure = refusal {
            pack(folder) { path -> if (path == "app.js") File(folder, path).writeText("let a = 1; let b = 2") }
        }
        assertEquals("folder_changed", failure.code)
        assertEquals(PublishException.EXIT_REFUSED, failure.exit)
    }

    @Test fun aFileTouchedWithTheSameSizeIsFolderChanged() {
        val folder = app("index.html" to "<p>hi</p>")
        val failure = refusal {
            pack(folder) { path ->
                File(folder, path).apply { writeText("<p>yo</p>"); setLastModified(lastModified() + 5_000) }
            }
        }
        assertEquals("folder_changed", failure.code)
    }

    @Test fun aFileRemovedOrSwappedForALinkIsFolderChanged() {
        val secret = temporary.newFile("secret.txt").apply { writeText("private") }
        val removed = app("index.html" to "<p>hi</p>", "gone.txt" to "x")
        assertEquals("folder_changed", refusal {
            pack(removed) { path -> if (path == "gone.txt") File(removed, path).delete() }
        }.code)

        val swapped = app("index.html" to "<p>hi</p>", "data.txt" to "private")
        assertEquals("folder_changed", refusal {
            pack(swapped) { path ->
                if (path == "data.txt") {
                    File(swapped, path).delete()
                    Files.createSymbolicLink(File(swapped, path).toPath(), secret.toPath())
                }
            }
        }.code)
    }

    @Test fun aFolderSwappedForALinkIsFolderChanged() {
        val outside = temporary.newFolder("elsewhere").also { File(it, "a.txt").writeText("x") }
        val folder = app("index.html" to "<p>hi</p>", "sub/a.txt" to "x")
        assertEquals("folder_changed", refusal {
            pack(folder) { path ->
                if (path == "sub/a.txt") {
                    File(folder, "sub").deleteRecursively()
                    Files.createSymbolicLink(File(folder, "sub").toPath(), outside.toPath())
                }
            }
        }.code)
    }

    @Test fun limitsAreCheckedBeforeAnythingIsRead() {
        val many = temporary.newFolder().also { folder ->
            File(folder, "index.html").writeText("x")
            repeat(PublishPacker.MAX_FILES) { File(folder, "f$it.txt").writeText("x") }
        }
        var read = 0
        assertEquals("too_many_files", refusal { pack(many) { read++ } }.code)

        val large = app("index.html" to "x")
        File(large, "big.bin").outputStream().use { out ->
            val block = ByteArray(1_000_000)
            repeat(20) { out.write(block) }
        }
        assertEquals("too_large", refusal { pack(large) { read++ } }.code)
        assertEquals(0, read)
    }

    @Test fun nameComesFromTheOptionThenTheManifestThenTheFolder() {
        val manifest = "senko.app.json" to """{"name":"  Shop "}"""
        assertEquals("Shop", pack(app("index.html" to "x", manifest)).name)
        assertEquals("Mine", pack(app("index.html" to "x", manifest), name = " Mine ").name)
        // An option that cleans to nothing falls through to the manifest, and so on down.
        assertEquals("Shop", pack(app("index.html" to "x", manifest), name = " \u200B\n").name)
        assertEquals("trip", pack(app("index.html" to "x", "senko.app.json" to """{"name":"\u0007"}"""), "trip").name)
        assertEquals("trip", pack(app("index.html" to "x", "senko.app.json" to "[1]"), "trip").name)
        assertEquals("trip", pack(app("index.html" to "x", "senko.app.json" to """{"name":7}"""), "trip").name)
        assertEquals("trip", pack(app("index.html" to "x", "senko.app.json" to "not json"), "trip").name)
        assertEquals("App", pack(app("index.html" to "x"), "\u202E").name)
    }

    @Test fun aNameIsOnePlainLineOfAtMostEightyCharacters() {
        assertEquals("Trip planner 2", PublishPacker.cleanName("  Trip\n\tplanner\u202E\u0007 2  "))
        assertEquals("a b", PublishPacker.cleanName("a\u00A0\u3000 \u2028b"))
        assertEquals("ab", PublishPacker.cleanName("a\u200B\u200D\uFEFFb"))
        assertNull(PublishPacker.cleanName(" \u0000\u200E "))
        assertNull(PublishPacker.cleanName(null))
        // Counted in whole characters: 80 emoji stay 80 emoji, though each takes two UTF-16 units.
        val emoji = "\uD83D\uDE00"
        assertEquals(emoji.repeat(80), PublishPacker.cleanName(emoji.repeat(90)))
        assertEquals("n".repeat(79) + emoji, PublishPacker.cleanName("n".repeat(79) + emoji + "tail"))
        assertEquals("n".repeat(79), PublishPacker.cleanName("n".repeat(79) + " tail"))
    }

    @Test fun pathsSortByCodePointNotByUtf16Unit() {
        // U+FF5E sorts after U+1F600 in UTF-16 units, before it by code point and in UTF-8.
        val folder = app("index.html" to "x", "\uD83D\uDE00.txt" to "x", "\uFF5E.txt" to "x", ".\uD83D\uDE00" to "x", ".\uFF5E" to "x")
        val packed = pack(folder)
        assertEquals(listOf("index.html", "\uFF5E.txt", "\uD83D\uDE00.txt"), packed.files.map { it.path })
        assertEquals(listOf(".\uFF5E", ".\uD83D\uDE00"), packed.skipped)
    }

    @Test(timeout = 20_000) fun aPipeIsSkippedAndNeverOpened() {
        val folder = app("index.html" to "x")
        // Opening a pipe with no writer would wait forever; the timeout is the failure.
        assertEquals(0, ProcessBuilder("mkfifo", File(folder, "pipe.txt").path).start().waitFor())
        val packed = pack(folder)
        assertEquals(listOf("index.html"), packed.files.map { it.path })
        assertEquals(listOf("pipe.txt"), packed.skipped)
    }

    @Test(timeout = 20_000) fun aFileSwappedForAPipeIsFolderChanged() {
        val folder = app("index.html" to "x", "data.txt" to "x")
        assertEquals("folder_changed", refusal {
            pack(folder) { path ->
                if (path == "data.txt") {
                    File(folder, path).delete()
                    assertEquals(0, ProcessBuilder("mkfifo", File(folder, path).path).start().waitFor())
                }
            }
        }.code)
    }

    @Test fun aFileAddedOrRemovedAfterItsNeighboursWereReadIsFolderChanged() {
        val added = app("index.html" to "x", "z.txt" to "x")
        var once = true
        assertEquals("folder_changed", refusal {
            pack(added) { if (once) { once = false; File(added, "late.js").writeText("new") } }
        }.code)

        val removed = app("index.html" to "x", "a.txt" to "x", "sub/b.txt" to "x")
        var first = true
        assertEquals("folder_changed", refusal {
            pack(removed) { if (first) { first = false; File(removed, "sub").deleteRecursively() } }
        }.code)

        // A new file that is hidden changes nothing that would be published, but the folder is
        // still being written to.
        val hidden = app("index.html" to "x")
        assertEquals("folder_changed", refusal { pack(hidden) { File(hidden, ".env").writeText("x") } }.code)
    }

    @Test fun aManifestIsReadAsStrictJson() {
        fun named(manifest: String) = pack(app("index.html" to "x", "senko.app.json" to manifest), "folder").name
        assertEquals("Shop", named("""{"name":"Shop","durable_objects":["A"],"n":-1.5e3,"t":[true,false,null,{}]}"""))
        assertEquals("Shop", named(" \n{ \"name\" : \"Sh\\u006fp\" }\n"))
        // What a lenient reader would accept and a strict one does not: the folder's name is used.
        for (manifest in listOf(
            """{'name':'Shop'}""", """{name:"Shop"}""", """{"name":"Shop",}""", """{"name":"Shop"} // note""",
            """/* note */ {"name":"Shop"}""", """{"name":"Shop"} {"name":"Other"}""", """{"name":"Shop" "x":1}""",
            """{"name":"Shop","n":01}""", """{"name":"Shop","n":NaN}""", "{\"name\":\"Sh\tp\"}",
            """{"name":"Shop";"x":1}""", """["Shop"]""", "\"Shop\"", "",
        )) assertEquals(manifest, "folder", named(manifest))
        // Bytes that are not UTF-8 are not text at all.
        val folder = app("index.html" to "x")
        File(folder, "senko.app.json").writeBytes("{\"name\":\"Sh".toByteArray() + byteArrayOf(0xC3.toByte(), 0x28) + "\"}".toByteArray())
        assertEquals("folder", pack(folder, "folder").name)
    }

    @Test fun aMissingIndexIsReportedBeforeTheCountAndTheCountBeforeTheSize() {
        val folder = temporary.newFolder()
        repeat(PublishPacker.MAX_FILES + 1) { File(folder, "f$it.txt").writeText("x") }
        File(folder, "big.bin").outputStream().use { out -> val block = ByteArray(1_000_000); repeat(21) { out.write(block) } }
        assertEquals("missing_index", refusal { pack(folder) }.code)
        File(folder, "index.html").writeText("x")
        assertEquals("too_many_files", refusal { pack(folder) }.code)
    }

    @Test fun whatIsShownHasNoHiddenCharacters() {
        assertEquals("/var/senko/workspace/gpj.exe", PublishPacker.visible("/var/senko/workspace/‮gpj​.exe\u0007"))
        assertEquals("/var/senko/workspace/my app", PublishPacker.visible("/var/senko/workspace/my app"))
    }

    @Test fun aSkippedListIsCutToAHundred() {
        val folder = app("index.html" to "x")
        repeat(150) { File(folder, ".git/objects/%03d".format(it)).apply { parentFile!!.mkdirs(); writeText("x") } }
        val packed = pack(folder)
        assertEquals(PublishPacker.SKIPPED_LIMIT, packed.skipped.size)
        assertEquals(".git/objects/000", packed.skipped.first())
    }

    @Test fun anIndexInsideASubfolderIsNotEnough() {
        assertEquals("missing_index", refusal { pack(app("site/index.html" to "x")) }.code)
        assertEquals("missing_index", refusal { pack(app(".index.html" to "x")) }.code)
    }
}
