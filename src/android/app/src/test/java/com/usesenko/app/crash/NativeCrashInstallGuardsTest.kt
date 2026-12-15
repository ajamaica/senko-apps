package com.usesenko.app.crash

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.lang.reflect.Modifier

/** Guards around installing the native crash handler: docs/cleanroom/android/native-crash-handler.md, Fixed after the rewrite. */
class NativeCrashInstallGuardsTest {
    @Test fun theKotlinEntryLetsOneThreadInAtATime() {
        val install = NativeCrashHandler::class.java.getMethod("install", File::class.java)
        assertTrue("install must be synchronised", Modifier.isSynchronized(install.modifiers))
    }

    @Test fun releasePackagingLeavesOutTheTestSupportLibraryAndNoAppCodeLoadsIt() {
        // Unit tests run with the module folder as the working directory.
        val build = File("build.gradle.kts").readText()
        val release = build.substringAfter("withBuildType(\"release\")", "")
        assertTrue(
            "release packaging must exclude the debug-only test library",
            release.substringBefore("\n}").contains("**/libsenko_crash_test_signals.so"),
        )
        val loaders = File("src/main").walkTopDown()
            .filter { it.isFile && it.extension in setOf("kt", "java") && it.readText().contains("senko_crash_test_signals") }
            .map { it.name }.toList()
        assertTrue("app code names the test library: $loaders", loaders.isEmpty())
        // The library is only built at all for the debug configuration.
        val cmake = File("src/main/cpp/CMakeLists.txt").readText()
        val guarded = cmake.substringAfter("if(CMAKE_BUILD_TYPE STREQUAL \"Debug\")").substringBefore("endif()")
        assertTrue(guarded.contains("senko_crash_test_signals"))
        assertFalse(cmake.replace(guarded, "").contains("add_library(senko_crash_test_signals"))
    }
}
