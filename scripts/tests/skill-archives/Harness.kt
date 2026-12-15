package com.usesenko.app.data.repository

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.ZipInputStream

fun main(args: Array<String>) {
    val directory = File(args[0])
    val cases = File(directory, "manifest.tsv").readLines()
    for (line in cases) {
        val (name, expected) = line.split('\t')
        val archive = File(directory, "$name.zip")
        if (expected == "error") {
            var refused = false
            try { SkillArchiveReader.read(archive.inputStream()) } catch (_: IllegalArgumentException) { refused = true }
            check(refused) { "Accepted $name" }
        } else {
            val entries = SkillArchiveReader.read(archive.inputStream())
            val packet = ByteBuffer.wrap(File(directory, "$name.local.packet").readBytes()).order(ByteOrder.LITTLE_ENDIAN)
            check(packet.int == 0x31414b53 && packet.int == entries.size)
            for (entry in entries) {
                val nameLength = packet.int; val dataLength = packet.int
                check(entry.name == ByteArray(nameLength).also(packet::get).toString(Charsets.UTF_8))
                check(entry.data.contentEquals(ByteArray(dataLength).also(packet::get)))
                check(entry.isDirectory == entry.name.endsWith('/'))
            }
            check(!packet.hasRemaining())
            val written = SkillArchiveReader.encode(entries.map { it.name to it.data })
            ZipInputStream(written.inputStream()).use { zip ->
                for (entry in entries) {
                    check(zip.nextEntry.name == entry.name)
                    check(zip.readBytes().contentEquals(entry.data))
                    zip.closeEntry()
                }
                check(zip.nextEntry == null)
            }
            File(directory, "$name.kotlin.zip").writeBytes(written)
        }
    }
    println("Kotlin/JNI: ${cases.size} shared archive cases passed")
}
