package com.usesenko.app.sandbox

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Where the app sets a variable for the guest, the user's variable of that name does not override it. Made-up values. */
class GuestEnvironmentComposeTest {
    @Test fun theAppsValueWinsAndTheUsersOthersPass() {
        val app = mapOf("PATH" to "/usr/bin", "TYPESAFE_API_KEY" to "managed-made-up", "https_proxy" to "", "HTTPS_PROXY" to "")
        val user = mapOf("PATH" to "/made/up", "TYPESAFE_API_KEY" to "user-made-up", "HTTPS_PROXY" to "http://made-up.stub.invalid", "OPENAI_API_KEY" to "k")
        val composed = GuestEnvironment.compose(app, user)
        assertEquals("/usr/bin", composed["PATH"])
        assertEquals("managed-made-up", composed["TYPESAFE_API_KEY"])
        assertEquals("", composed["HTTPS_PROXY"])
        assertEquals("k", composed["OPENAI_API_KEY"])
    }

    @Test fun aNameTheAppDoesNotSetThisTimeIsTheUsers() {
        assertEquals("user-made-up", GuestEnvironment.compose(mapOf("PATH" to "/usr/bin"), mapOf("TYPESAFE_API_KEY" to "user-made-up"))["TYPESAFE_API_KEY"])
    }

    @Test fun everyPlaceThatBuildsTheGuestEnvironmentComposesIt() {
        for (path in listOf("sandbox/sessions/ExecutionCoordinator.kt", "sandbox/sessions/TerminalSession.kt")) {
            val source = File("src/main/java/com/usesenko/app/$path").readText()
            assertTrue(path, "GuestEnvironment.compose(" in source)
            assertTrue(path, "+ envVarRepository?.allAsDict()" !in source && "+ ExecutionCoordinator.envVarRepository?.allAsDict()" !in source)
        }
    }
}
