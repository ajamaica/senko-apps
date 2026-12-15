package com.usesenko.app.data.repository

import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Byte transport only; the shared Rust codec validates and decodes the entire ZIP. */
internal object SkillArchiveReader {
    data class ZipEntryData(val name: String, val isDirectory: Boolean, val data: ByteArray)
    const val ARCHIVE_LIMIT = 20 * 1024 * 1024
    /** The most entries an archive may hold, and the most files and folders a URL import fetches beside its document. */
    const val ENTRY_LIMIT = 2048
    /** The most an archive may expand to, and the most the files of a URL import may weigh in sum. */
    const val EXPANDED_LIMIT = 40 * 1024 * 1024
    private const val PACKET_LIMIT = 64 * 1024 * 1024

    fun read(input: InputStream): List<ZipEntryData> = input.use {
        val bytes = it.readBytesBounded(ARCHIVE_LIMIT)
        val packet = ByteBuffer.wrap(NativeSkillArchive.call(4, bytes)).order(ByteOrder.LITTLE_ENDIAN)
        require(packet.remaining() >= 8 && packet.int == 0x31414b53) { "Invalid skill packet" }
        val count = packet.int
        require(count in 0..ENTRY_LIMIT) { "Invalid skill entry count" }
        val entries = List(count) {
            require(packet.remaining() >= 8) { "Truncated skill packet" }
            val nameSize = packet.int
            val dataSize = packet.int
            require(nameSize >= 0 && dataSize >= 0 && nameSize.toLong() + dataSize <= packet.remaining()) { "Truncated skill packet" }
            val name = ByteArray(nameSize).also(packet::get).toString(Charsets.UTF_8)
            ZipEntryData(name, name.endsWith('/'), ByteArray(dataSize).also(packet::get))
        }
        require(!packet.hasRemaining()) { "Trailing skill packet bytes" }
        entries
    }

    fun encode(files: List<Pair<String, ByteArray>>): ByteArray {
        require(files.size <= ENTRY_LIMIT) { "Too many skill archive entries" }
        val names = files.map { it.first.toByteArray(Charsets.UTF_8) }
        require(names.all { it.size <= 65535 }) { "Skill path too long" }
        val expanded = files.sumOf { it.second.size.toLong() }
        val size = 8L + files.size * 8L + names.sumOf { it.size.toLong() } + expanded
        require(expanded <= EXPANDED_LIMIT && size <= PACKET_LIMIT) { "Skill archive too large" }
        val packet = ByteBuffer.allocate(size.toInt()).order(ByteOrder.LITTLE_ENDIAN)
        packet.putInt(0x31414b53).putInt(files.size)
        files.forEachIndexed { index, file ->
            packet.putInt(names[index].size).putInt(file.second.size).put(names[index]).put(file.second)
        }
        return NativeSkillArchive.call(3, packet.array())
    }

    internal fun InputStream.readBytesBounded(limit: Int): ByteArray {
        val output = java.io.ByteArrayOutputStream()
        val chunk = ByteArray(8192)
        while (true) {
            val count = read(chunk, 0, minOf(chunk.size, limit - output.size() + 1))
            if (count < 0) break
            require(count > 0 && count <= limit - output.size()) { "Skill archive too large or unreadable" }
            output.write(chunk, 0, count)
        }
        return output.toByteArray()
    }
}

internal object NativeSkillArchive {
    init { System.loadLibrary("senko_core_jni") }
    external fun call(action: Int, input: ByteArray): ByteArray
}
