package com.usesenko.app.decks.office

import org.json.JSONObject
import java.io.File

/**
 * The Slides JVM tests' shared case files under `src/` (the JSON files in src/shared/decks/ui, the engine catalog
 * src/shared/core/decks/engine/controls.json), found by walking up from the working directory. The one loader for
 * SlideShortcutsTest and SlideCanvasTest. iOS twin: SlidesSharedCases.swift.
 */
internal object SlidesSharedCases {
    fun read(path: String): JSONObject {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            val candidate = File(dir, "src/$path")
            if (candidate.isFile) return JSONObject(candidate.readText())
            dir = dir.parentFile
        }
        throw AssertionError("src/$path not found above ${File("").absolutePath}")
    }
}
