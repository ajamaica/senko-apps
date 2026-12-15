package com.usesenko.app.provider

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody
import okio.Buffer
import okio.BufferedSource
import okio.ForwardingSource
import okio.buffer
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException

class ModelCatalogSourceTest {
    @get:Rule val folder = TemporaryFolder()

    private class Body(private val failRead: Boolean = false) : ResponseBody() {
        var closed = false
        private val bytes = object : ForwardingSource(Buffer().writeUtf8("catalog")) {
            override fun read(sink: Buffer, byteCount: Long): Long {
                if (failRead) throw IOException("read failed")
                return super.read(sink, byteCount)
            }
            override fun close() { closed = true; super.close() }
        }.buffer()
        override fun contentType() = "application/json".toMediaType()
        override fun contentLength() = 7L
        override fun source(): BufferedSource = bytes
    }

    private fun source(body: Body, code: Int = 200): ModelCatalogSource {
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1)
                .code(code).message("test").body(body).build()
        }.build()
        return ModelCatalogSource({ null }, { null }, client, "https://example.test/catalog")
    }

    @Test fun `response is closed after a successful fetch`() {
        val body = Body()
        assertEquals("catalog", source(body).fetch())
        assertTrue(body.closed)
    }

    @Test fun `response is closed on HTTP failure`() {
        val body = Body()
        assertThrows(IOException::class.java) { source(body, 503).fetch() }
        assertTrue(body.closed)
    }

    @Test fun `response is closed when reading its body throws`() {
        val body = Body(failRead = true)
        assertThrows(IOException::class.java) { source(body).fetch() }
        assertTrue(body.closed)
    }

    @Test fun `disk format and timestamp round trip without requiring Android context`() {
        val file = File(folder.root, "models-dev-cache/api.json")
        val source = ModelCatalogSource({ file }, { null }, OkHttpClient(), "https://example.test")
        assertNull(source.readDisk())
        source.writeDisk("""{"catalog":"data"}""")
        assertTrue(file.setLastModified(123_000))
        assertEquals(ModelCatalogStore.DiskEntry("""{"catalog":"data"}""", 123_000), source.readDisk())
    }

    @Test fun `bundled stream is closed after reading`() {
        var closed = false
        val stream = object : ByteArrayInputStream("bundle".toByteArray()) {
            override fun close() { closed = true; super.close() }
        }
        val source = ModelCatalogSource({ null }, { stream }, OkHttpClient(), "https://example.test")
        assertEquals("bundle", source.readBundled())
        assertTrue(closed)
    }

    @Test fun `missing platform paths are harmless`() {
        val source = ModelCatalogSource({ null }, { null }, OkHttpClient(), "https://example.test")
        assertNull(source.readDisk())
        assertNull(source.readBundled())
        source.writeDisk("ignored until initialized")
    }
}
