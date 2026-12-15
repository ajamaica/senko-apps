package com.usesenko.app.backup

import java.io.File
import java.util.Random
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Each member is deflated or stored by what its bytes look like, not by its name. Generated data only. */
class BackupZipStoreByContentTest {
    @get:Rule val tmp = TemporaryFolder()

    private val vocabulary = listOf(
        "analysis", "config", "request", "retry", "check", "log", "session",
        "分析", "配置", "网络", "请求", "失败", "重试", "检查", "日志",
    )

    /** Chat-like JSONL: many short message records drawn from a small mixed-script vocabulary. */
    private fun messageLines(records: Int = 1_200): ByteArray {
        val random = Random(7)
        val text = StringBuilder()
        repeat(records) { index ->
            val words = (1..40).joinToString(" ") { vocabulary[random.nextInt(vocabulary.size)] }
            text.append("""{"t":"MessageV2","v":1,"d":{"id":"${random.nextLong()}","role":"user","parts":[{"type":"text","value":"$words"}],"sortOrder":$index}}""")
            text.append('\n')
        }
        return text.toString().toByteArray(Charsets.UTF_8)
    }

    /** Random bytes behind a JPEG start-of-image marker. */
    private fun jpegLike(): ByteArray = ByteArray(200_000).also { bytes ->
        Random(11).nextBytes(bytes)
        bytes[0] = 0xFF.toByte(); bytes[1] = 0xD8.toByte(); bytes[2] = 0xFF.toByte()
    }

    @Test fun decisionTable() {
        val isoMedia = ByteArray(64).also { "ftyp".toByteArray().copyInto(it, destinationOffset = 4) }
        val noise = ByteArray(200_000).also { Random(3).nextBytes(it) }
        val cases = listOf(
            "chat jsonl" to (messageLines() to false),
            "jpeg" to (jpegLike() to true),
            "iso media ftyp" to (isoMedia to true),
            "random noise" to (noise to true),
            "empty" to (ByteArray(0) to true),
            "one byte" to (ByteArray(1) to true),
            "64 KiB of zeros" to (ByteArray(64 * 1024) to false),
        )
        for ((label, case) in cases) {
            val (bytes, store) = case
            assertEquals(label, store, BackupZip.shouldStoreBytes(bytes))
        }
    }

    @Test fun aMixedArchiveDeflatesTextAndStoresMedia() {
        val staging = tmp.newFolder("staging")
        val jsonl = messageLines()
        val jpeg = jpegLike()
        val blobName = "blobs/ff/" + "ff".repeat(32)
        File(staging, "data").mkdirs()
        File(staging, "data/messages.jsonl").writeBytes(jsonl)
        File(staging, blobName).apply { parentFile?.mkdirs(); writeBytes(jpeg) }
        File(staging, "manifest.json").writeText("""{"backupId":"x"}""")
        val archive = File(tmp.newFolder("out"), "backup.zip")

        BackupZip.archive(staging, archive)
        ZipFile(archive).use { zip ->
            assertEquals(ZipEntry.DEFLATED, zip.getEntry("data/messages.jsonl").method)
            assertEquals(ZipEntry.STORED, zip.getEntry(blobName).method)
        }

        val extracted = tmp.newFolder("extracted")
        BackupZip.extract(archive, extracted)
        assertArrayEquals(jsonl, File(extracted, "data/messages.jsonl").readBytes())
        assertArrayEquals(jpeg, File(extracted, blobName).readBytes())
    }

    @Test fun chatTextShrinksToLessThanHalf() {
        val staging = tmp.newFolder("staging")
        val jsonl = messageLines(4_000)
        File(staging, "data").mkdirs()
        File(staging, "data/messages.jsonl").writeBytes(jsonl)
        val archive = File(tmp.newFolder("out"), "backup.zip")

        BackupZip.archive(staging, archive)
        assertTrue("archive ${archive.length()} of raw ${jsonl.size}", archive.length() < jsonl.size / 2)
    }
}
