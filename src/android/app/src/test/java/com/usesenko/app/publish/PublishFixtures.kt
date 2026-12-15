package com.usesenko.app.publish

import org.json.JSONObject
import java.io.File

/** The shared contract's fixtures (src/shared/publish/fixtures), the same files iOS tests. */
internal object PublishFixtures {
    private fun srcFile(path: String): File =
        File("../../$path").takeIf { it.exists() } ?: File("../../../$path")

    fun pack(name: String): File = srcFile("shared/publish/fixtures/pack/$name")
    fun opened(name: String): PublishDirectory = NioPublishDirectory.open(pack(name))!!
    val expectedPacks: JSONObject get() = JSONObject(srcFile("shared/publish/fixtures/pack/expected.json").readText())
    val cases: JSONObject get() = JSONObject(srcFile("shared/publish/fixtures/cases.json").readText())
}
