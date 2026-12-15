package com.usesenko.app.provider

import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.IOException
import java.io.InputStream

/** Platform I/O adapter. The store decides when these operations are needed. */
internal class ModelCatalogSource(
    private val cacheFile: () -> File?,
    private val bundle: () -> InputStream?,
    private val client: OkHttpClient,
    private val endpoint: String,
) : ModelCatalogStore.Source {
    override fun readDisk(): ModelCatalogStore.DiskEntry? {
        val file = cacheFile()?.takeIf(File::exists) ?: return null
        return ModelCatalogStore.DiskEntry(file.readText(), file.lastModified())
    }

    override fun readBundled(): String? = bundle()?.bufferedReader()?.use { it.readText() }

    override fun fetch(): String? {
        val request = Request.Builder().url(endpoint).build()
        return client.newCall(request).execute().use { response ->
            if (!response.isSuccessful) throw IOException("models.dev HTTP ${response.code}")
            response.body?.string()
        }
    }

    override fun writeDisk(json: String) {
        val file = cacheFile() ?: return
        file.parentFile?.mkdirs()
        file.writeText(json)
    }
}
