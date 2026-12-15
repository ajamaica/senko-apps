package com.usesenko.app.office.core

import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.io.File
import java.nio.file.Files

/** Shared conformance fixtures in src/shared/docs (iOS: OfficeFixtures.swift). */
object OfficeFixtures {
    /** Tests run from src/android/app (Gradle) or src/android (some IDE runners). */
    val root: File = listOf(File("../../shared/docs"), File("../../../shared/docs")).first { it.isDirectory }

    val templateNames = listOf("blank", "letter", "resume", "report")

    fun fixture(name: String) = File(root, "fixtures/$name")
    fun edge(name: String) = File(root, "edge/$name")
    fun template(name: String) = File(root, "templates/$name.docx")

    /** Any file under src/shared/docs, by its path there. */
    fun url(path: String) = File(root, path)

    /** A JSON file under src/shared/docs as plain maps, lists, strings, numbers and booleans. */
    fun json(path: String): Any? = plain(JSONTokener(url(path).readText()).nextValue())

    private fun plain(value: Any?): Any? = when (value) {
        is JSONObject -> value.toMap()
        is JSONArray -> value.toList()
        JSONObject.NULL -> null
        else -> value
    }

    fun temporaryDirectory(): File = Files.createTempDirectory("office-").toFile()
}
