package com.usesenko.app.ui.components

import android.content.ContextWrapper
import android.media.MediaPlayer
import java.io.File
import java.io.IOException
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ProbePlaybackTest {
    private val cache = Files.createTempDirectory("probe-playback").toFile()
    private val context = object : ContextWrapper(null) { override fun getCacheDir(): File = cache }
    private val warnings = mutableListOf<String>()

    private class FakePlayer(private val prepareError: Exception? = null) : MediaPlayer() {
        var errors: OnErrorListener? = null
        var released = 0
        var started = 0
        override fun setDataSource(path: String) = Unit
        override fun setOnCompletionListener(listener: OnCompletionListener?) = Unit
        override fun setOnErrorListener(listener: OnErrorListener?) { errors = listener }
        override fun prepare() { prepareError?.let { throw it } }
        override fun start() { started++ }
        override fun release() { released++ }
    }

    private fun playback(player: FakePlayer) = ProbePlayback(context, byteArrayOf(1), { player }, { warnings += it })

    @After fun clean() { cache.deleteRecursively() }

    @Test fun invalidAudioIsLoggedAndReleased() {
        val player = FakePlayer(IOException("/private/path"))
        var completed = 0
        assertFalse(playback(player).play { completed++ })
        assertEquals(listOf("Audio reply can't play: IOException"), warnings)
        assertEquals(1, player.released)
        assertEquals(0, player.started)
        assertEquals(0, completed)
    }

    @Test fun anErrorDuringPlaybackIsLoggedAndEndsThePlay() {
        val player = FakePlayer()
        var completed = 0
        assertTrue(playback(player).play { completed++ })
        assertTrue(player.errors!!.onError(player, 1, -1004))
        assertEquals(listOf("Audio reply stopped: error 1/-1004"), warnings)
        assertEquals(1, completed)
    }

    @Test fun cleanPlaybackLogsNothing() {
        val player = FakePlayer()
        assertTrue(playback(player).play {})
        assertEquals(1, player.started)
        assertTrue(warnings.isEmpty())
    }
}
