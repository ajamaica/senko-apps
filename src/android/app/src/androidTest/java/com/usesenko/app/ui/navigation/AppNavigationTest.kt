package com.usesenko.app.ui.navigation

import android.content.Context
import android.content.ContextWrapper
import android.content.res.Configuration
import android.os.LocaleList
import androidx.activity.compose.setContent
import androidx.activity.ComponentActivity
import androidx.compose.runtime.Recomposer
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.platform.AndroidUiDispatcher
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.*
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import androidx.navigation.NavGraph
import androidx.navigation.NavHostController
import androidx.navigation.compose.rememberNavController
import androidx.room.Room
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.data.db.AppDatabase
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.repository.*
import com.usesenko.app.ui.theme.SenkoTheme
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Before
import org.junit.After
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID

/** Public routing helpers and a real native navigation graph; no target bodies read. */
class AppNavigationTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val arguments get() = InstrumentationRegistry.getArguments()
    private val externalLaunches = java.util.concurrent.CopyOnWriteArrayList<android.content.Intent>()
    private var priorTimeZone: java.util.TimeZone? = null
    private var graphBackgroundArgb: Int = 0

    @Before fun isolatedPackage() {
        val isolated = instrumentation.targetContext.packageName == "com.usesenko.app.navigationchecks"
        if (arguments.getString("navigationIsolated") == "true") assertTrue("Isolated navigation fixture required", isolated)
        else org.junit.Assume.assumeTrue(isolated)
        priorTimeZone = java.util.TimeZone.getDefault()
        java.util.TimeZone.setDefault(java.util.TimeZone.getTimeZone("UTC"))
        val original = arguments.getString("navigationOriginal") == "true"
        fun hasFacade(name: String): Boolean = try {
            Class.forName("com.usesenko.app.ui.navigation.$name", false, javaClass.classLoader)
            true
        } catch (_: ClassNotFoundException) { false }
        assertEquals("Current navigation facade must match the requested source mode", !original, hasFacade("AppNavigationKt"))
        assertEquals("Original navigation facade must match the requested source mode", original, hasFacade("OriginalNavigationKt"))
        assertEquals("Current safety facade must match the requested source mode", !original, hasFacade("NavigationActionsKt"))
        assertEquals("Original safety facade must match the requested source mode", original, hasFacade("OriginalSafeNavigationKt"))
    }

    @After fun restoreTimeZone() {
        priorTimeZone?.let(java.util.TimeZone::setDefault)
    }

    private fun observe(name: String, actual: JSONObject) {
        android.util.Log.i("SenkoNavigationCheck", "${arguments.getString("navigationRunId")}|$name|$actual")
        if (arguments.getString("navigationRecord") == "true") return
        val expected = instrumentation.context.assets.open("app-navigation.json").bufferedReader().use {
            JSONObject(it.readText()).getJSONObject(name)
        }
        assertEquals(name, expected.toString(), actual.toString())
    }

    @Test fun routeHelperContracts() {
        val inputs = listOf("", "fixture", "two words", "dir/file", "?q=x#y", "a+b%25", "日本語😀", "../item", "line\nbreak")
        val single = linkedMapOf<String, (String) -> String>(
            "chat" to Routes::chat,
            "providerDetail" to Routes::providerDetail,
            "shadowVoiceDetail" to Routes::shadowVoiceDetail,
            "modelGroupDetail" to Routes::modelGroupDetail,
            "addModelsToGroup" to Routes::addModelsToGroup,
            "addCustomModel" to Routes::addCustomModel,
            "mirrorCategoryDetail" to Routes::mirrorCategoryDetail,
            "skillDetail" to Routes::skillDetail,
            "skillFileDefault" to { Routes.skillFile(it) },
            "chatFiles" to { Routes.chatFiles(it) },
            "terminalCommand" to { Routes.terminal(initCommand = it) },
            "terminalSession" to { Routes.terminal(sessionId = it) },
            "mountedFoldersDetail" to Routes::mountedFoldersDetail,
            "sharedFoldersDetail" to Routes::sharedFoldersDetail,
            "scheduledTaskEdit" to { Routes.scheduledTaskEdit(it) },
            "scheduledTaskRuns" to Routes::scheduledTaskRuns,
            "logDetail" to Routes::logDetail,
            "sessionStorageDetail" to Routes::sessionStorageDetail,
            "memoryGlobal" to { Routes.memoryFileEdit(it, true) },
            "memorySession" to { Routes.memoryFileEdit(it, false) },
        )
        single.forEach { (name, operation) ->
            observe("route-$name", JSONObject().put("values", JSONArray(inputs.map(operation))))
        }
        observe("route-defaults", JSONObject().put("terminal", Routes.terminal())
            .put("chatFiles", Routes.chatFiles()).put("scheduledTaskEdit", Routes.scheduledTaskEdit()))
        inputs.forEachIndexed { index, first ->
            observe("route-pairs-$index", JSONObject()
                .put("skillFile", JSONArray(inputs.map { Routes.skillFile(first, it) }))
                .put("modelEntry", JSONArray(inputs.map { Routes.modelEntryDetail(first, it) }))
                .put("terminal", JSONArray(inputs.map { Routes.terminal(first, it) })))
        }
    }

    @Test fun routeEncodingPunctuationAndControlCharacters() {
        listOf("AZaz09-_.!~*'() :;,@$=&[]", "\u0000\t\r").forEachIndexed { index, value ->
            observe("route-encoding-extra-$index", JSONObject()
                .put("skillFile", Routes.skillFile(value, value))
                .put("modelEntry", Routes.modelEntryDetail(value, value))
                .put("terminal", Routes.terminal(value, value))
                .put("chatFiles", Routes.chatFiles(value)))
        }
    }

    @Test fun safeNavigationLifecycleAndBackContracts() = nativeGraph(false) { controller, context ->
        var builderCalls = 0
        fun checkpoint(name: String, inspectedController: NavHostController = controller, action: () -> Any?) {
            instrumentation.runOnMainSync {
                var failure: String? = null
                var returned: Any? = null
                try { returned = action() } catch (error: Exception) { failure = error.javaClass.simpleName }
                observe("safe-navigation-$name", JSONObject()
                    .put("error", failure ?: JSONObject.NULL)
                    .put("returned", if (returned is Boolean) returned else JSONObject.NULL)
                    .put("builderCalls", builderCalls)
                    .put("route", inspectedController.currentDestination?.route ?: JSONObject.NULL)
                    .put("backStack", JSONArray(inspectedController.currentBackStack.value.map { it.destination.route ?: "<graph>" })))
            }
        }
        awaitSettled(controller)
        checkpoint("rapid-forward") {
            controller.safeNavigate(Routes.SETTINGS)
            controller.safeNavigate(Routes.ABOUT) { builderCalls++ }
        }
        awaitSettled(controller)
        checkpoint("duplicate") { controller.safeNavigate(Routes.SETTINGS) { builderCalls++ } }
        awaitSettled(controller)
        checkpoint("custom-options") {
            controller.safeNavigate(Routes.ABOUT) {
                builderCalls++
                launchSingleTop = true
                popUpTo(Routes.SETTINGS) { inclusive = false }
            }
        }
        awaitSettled(controller)
        checkpoint("rapid-back") {
            val first = controller.safePopBackStack()
            val second = controller.safePopBackStack()
            observe("safe-navigation-back-results", JSONObject().put("first", first).put("second", second))
        }
        awaitSettled(controller)
        checkpoint("unknown-route") { controller.safeNavigate("navigation-contract-does-not-exist") { builderCalls++ } }
        checkpoint("illegal-argument") { controller.safeNavigate(Routes.ABOUT) { builderCalls++; throw IllegalArgumentException("fixture") } }
        checkpoint("illegal-state") { controller.safeNavigate(Routes.ABOUT) { builderCalls++; throw IllegalStateException("fixture") } }
        checkpoint("runtime-exception") { controller.safeNavigate(Routes.ABOUT) { builderCalls++; throw RuntimeException("fixture") } }
        checkpoint("single-top") { controller.safeNavigate(Routes.SETTINGS) { builderCalls++; launchSingleTop = true } }
        awaitSettled(controller)
        // Direct pops prepare the root boundary without depending on the helper under test.
        instrumentation.runOnMainSync { controller.popBackStack(Routes.SESSION_LIST, false) }
        awaitSettled(controller)
        checkpoint("root-back") { controller.safePopBackStack() }
        checkpoint("empty-back") { controller.safePopBackStack() }
        checkpoint("empty-forward") { controller.safeNavigate(Routes.SETTINGS) { builderCalls++ } }
        // Keep the main controller nonempty so inspecting it by mistake cannot
        // satisfy the detached controller's empty-state observations.
        instrumentation.runOnMainSync { controller.navigate(Routes.SETTINGS) }
        awaitSettled(controller)
        val detached = NavHostController(context)
        checkpoint("detached-back", detached) { detached.safePopBackStack() }
        checkpoint("detached-forward", detached) { detached.safeNavigate(Routes.SETTINGS) { builderCalls++ } }
    }

    @Test fun safeNavigationExplicitLifecycleContracts() = nativeGraph(false) { controller, _ ->
        val states = listOf(androidx.lifecycle.Lifecycle.State.CREATED,
            androidx.lifecycle.Lifecycle.State.STARTED, androidx.lifecycle.Lifecycle.State.RESUMED)
        for (state in states) {
            for (forward in listOf(true, false)) {
                instrumentation.runOnMainSync { controller.navigate(Routes.SETTINGS) }
                awaitSettled(controller)
                instrumentation.runOnMainSync {
                    val entry = requireNotNull(controller.currentBackStackEntry)
                    val previous = entry.maxLifecycle
                    var called = false
                    var result: Boolean? = null
                    try {
                        entry.maxLifecycle = state
                        val actualState = entry.lifecycle.currentState.name
                        if (forward) controller.safeNavigate(Routes.ABOUT) { called = true }
                        else result = controller.safePopBackStack()
                        observe("safe-lifecycle-${state.name}-${if (forward) "forward" else "back"}", JSONObject()
                            .put("state", actualState).put("builderCalled", called)
                            .put("returned", result ?: JSONObject.NULL)
                            .put("route", controller.currentDestination?.route ?: JSONObject.NULL)
                            .put("backStack", JSONArray(controller.currentBackStack.value.map { it.destination.route ?: "<graph>" })))
                    } finally { entry.maxLifecycle = previous }
                }
                awaitSettled(controller)
                instrumentation.runOnMainSync { controller.popBackStack(Routes.SESSION_LIST, false) }
                awaitSettled(controller)
            }
        }
    }

    @Test fun optionalRepositoryDestinationBindings() {
        for (available in listOf(false, true)) {
            nativeGraph(available) { controller, _ ->
                val routes = linkedMapOf(
                    "environment" to Routes.ENV_VARS,
                    "skills" to Routes.SKILLS,
                    "memory" to Routes.MEMORY,
                    "soul" to Routes.SOUL,
                    "mcp" to Routes.MCP,
                )
                for ((name, route) in routes) {
                    instrumentation.runOnMainSync { controller.navigate(route) }
                    screen("optional-$available-$name", controller)
                    instrumentation.runOnMainSync { controller.popBackStack(Routes.SESSION_LIST, false) }
                    awaitSettled(controller)
                }
            }
        }
    }

    @Test fun rootFileBrowserReadErrorBindings() {
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        try {
            nativeGraph(true, isolateRuntime = true, prepare = { _, _, _ ->
                val runtime = com.usesenko.app.sandbox.SandboxKernel.runtime
                runtime.withFiles(writing = true) { files ->
                    files.path("/root-fixture.txt", writing = true).apply {
                        writeText("Selected root browser content")
                        setLastModified(1_700_000_000_000L)
                    }
                }
                runtime.withFiles { files ->
                    assertEquals("Selected root browser content", files.read("/root-fixture.txt").toString(Charsets.UTF_8))
                }
            }) { controller, context ->
                fun checkpoint(name: String) {
                    awaitSettled(controller)
                    instrumentation.runOnMainSync {
                        observe(name, JSONObject().put("route", controller.currentDestination?.route)
                            .put("backStack", JSONArray(controller.currentBackStack.value.map { it.destination.route ?: "<graph>" })))
                    }
                }
                instrumentation.runOnMainSync { controller.navigate(Routes.FILE_BROWSER) }
                awaitSettled(controller)
                ui.waitUntil(5_000) { ui.onAllNodes(hasScrollToNodeAction()).fetchSemanticsNodes().isNotEmpty() }
                ui.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("root-fixture.txt"))
                ui.onNodeWithText("root-fixture.txt").assertExists()
                val browser = rememberedInstances(com.usesenko.app.ui.sandbox.FileBrowserViewModel::class.java).single()
                observe("root-browser-binding", browserBinding(browser, context))
                checkpoint("root-browser-files")
                activateRow("root-fixture.txt")
                val errorText = "Could not open root-fixture.txt"
                ui.waitUntil(5_000) { ui.onAllNodesWithText(errorText).fetchSemanticsNodes().isNotEmpty() }
                val displayed = ui.onNodeWithText(errorText).fetchSemanticsNode().config[SemanticsProperties.Text].joinToString { it.text }
                observe("root-browser-read-error", JSONObject().put("text", displayed))
                ui.onNodeWithText("OK").performClick()
                checkpoint("root-browser-error-dismissed")
                instrumentation.runOnMainSync {
                    assertSame(priorItem, FilePreviewHolder.currentItem)
                    assertSame(priorBrowser, FilePreviewHolder.fileBrowserViewModel)
                    observe("root-browser-holder-untouched", JSONObject()
                        .put("item", FilePreviewHolder.currentItem === priorItem)
                        .put("browser", FilePreviewHolder.fileBrowserViewModel === priorBrowser))
                }
                ui.onNodeWithTag("files.close").performClick()
                screen("root-browser-back", controller)
            }
        } finally {
            instrumentation.runOnMainSync {
                FilePreviewHolder.currentItem = priorItem
                FilePreviewHolder.fileBrowserViewModel = priorBrowser
            }
        }
    }

    @Suppress("UNCHECKED_CAST")
    @Test fun navigationTransitionCallbacks() = nativeGraph(false) { controller, context ->
        instrumentation.runOnMainSync {
            val root = ui.activity.findViewById<android.view.ViewGroup>(android.R.id.content)
            val host = root.getChildAt(0) as androidx.compose.ui.platform.AbstractComposeView
            val composition = androidx.compose.ui.platform.AbstractComposeView::class.java
                .getDeclaredField("composition").apply { isAccessible = true }.get(host)
            val visited = java.util.Collections.newSetFromMap(java.util.IdentityHashMap<Any, Boolean>())
            val callbacks = linkedMapOf<String, MutableSet<Any>>()
            val hostSettings = linkedMapOf<String, MutableSet<Any?>>()
            fun scan(value: Any?, depth: Int) {
                if (value == null || depth > 20 || visited.size > 30_000 || !visited.add(value)) return
                if (value is Array<*>) { value.forEach { scan(it, depth + 1) }; return }
                val type = value.javaClass
                if (!type.name.startsWith("androidx.compose.") && !type.name.startsWith("androidx.navigation.compose.")) return
                for (field in type.declaredFields) {
                    if (java.lang.reflect.Modifier.isStatic(field.modifiers) || field.type.isPrimitive) continue
                    val child = runCatching { field.isAccessible = true; field.get(value) }.getOrNull()
                    val name = field.name.removePrefix("$")
                    if (type.name.startsWith("androidx.navigation.compose.NavHostKt") &&
                        name in setOf("enterTransition", "exitTransition", "popEnterTransition", "popExitTransition") && child != null) {
                        callbacks.getOrPut(name) { java.util.Collections.newSetFromMap(java.util.IdentityHashMap<Any, Boolean>()) }.add(child)
                    }
                    if (type.name.startsWith("androidx.navigation.compose.NavHostKt") && name in setOf("contentAlignment", "sizeTransform"))
                        hostSettings.getOrPut(name) { linkedSetOf() }.add(child)
                    scan(child, depth + 1)
                }
            }
            scan(composition, 0)
            observe("transition-callback-discovery", JSONObject().put("counts", JSONObject(callbacks.mapValues { it.value.size })))
            assertEquals(setOf("enterTransition", "exitTransition", "popEnterTransition", "popExitTransition"), callbacks.keys)
            fun field(value: Any, name: String): Any? = value.javaClass.getDeclaredField(name).apply { isAccessible = true }.get(value)
            fun spec(value: Any): JSONObject = when (value) {
                is androidx.compose.animation.core.TweenSpec<*> -> {
                    val easing = value.easing
                    JSONObject().put("type", "tween").put("duration", value.durationMillis).put("delay", value.delay)
                        .put("easingSamples", JSONArray((0..8).map { easing.transform(it / 8f) }))
                        .apply {
                            if (easing is androidx.compose.animation.core.CubicBezierEasing)
                                put("bezier", JSONArray(listOf("a", "b", "c", "d").map { field(easing, it) }))
                        }
                }
                is androidx.compose.animation.core.SpringSpec<*> -> JSONObject().put("type", "spring")
                    .put("dampingRatio", value.dampingRatio).put("stiffness", value.stiffness)
                    .put("visibilityThreshold", value.visibilityThreshold?.toString() ?: JSONObject.NULL)
                else -> error("Uncharacterized SDK animation spec: ${value.javaClass.name}")
            }
            val destinations = controller.graph.toList().filter { it.navigatorName == "composable" }.sortedBy { it.route }
            fun entries(seed: String) = destinations.map { destination ->
                val values = android.os.Bundle()
                destination.arguments.forEach { (name, argument) ->
                    when (argument.type.name) {
                        "string" -> values.putString(name, "$seed-$name")
                        "boolean" -> values.putBoolean(name, seed == "target")
                        else -> error("Uncharacterized navigation argument type ${argument.type.name}")
                    }
                }
                androidx.navigation.NavBackStackEntry.create(context, destination, values, id = "$seed-${destination.route}")
            }
            val initialEntries = entries("initial")
            val targetEntries = entries("target")
            val pairs = initialEntries.flatMap { initial -> targetEntries.map { initial to it } + (initial to initial) }
            assertEquals(setOf("contentAlignment", "sizeTransform"), hostSettings.keys)
            assertEquals(setOf(null), hostSettings.getValue("sizeTransform"))
            observe("transition-inventory", JSONObject().put("routes", JSONArray(destinations.map { it.route }))
                .put("pairs", pairs.size).put("hostAlignment", JSONArray(hostSettings.getValue("contentAlignment").map { it.toString() }.sorted())))
            for (destination in controller.graph.toList().filter { it.navigatorName == "dialog" }) {
                val properties = field(destination, "dialogProperties") as androidx.compose.ui.window.DialogProperties
                observe("transition-dialog-${destination.route}", JSONObject()
                    .put("dismissOnBackPress", properties.dismissOnBackPress)
                    .put("dismissOnClickOutside", properties.dismissOnClickOutside)
                    .put("securePolicy", properties.securePolicy.name)
                    .put("usePlatformDefaultWidth", properties.usePlatformDefaultWidth)
                    .put("decorFitsSystemWindows", properties.decorFitsSystemWindows))
            }
            fun optionalField(value: Any, name: String): Any? =
                if (value is androidx.navigation.compose.ComposeNavigator.Destination ||
                    value.javaClass.name.startsWith("androidx.navigation.compose.ComposeNavGraphNavigator")) field(value, name)
                else null
            for ((name, candidates) in callbacks) {
                assertEquals("One host callback must be selected", 1, candidates.size)
                val variants = linkedMapOf<String, Int>()
                val assignments = java.security.MessageDigest.getInstance("SHA-256")
                for ((initial, target) in pairs) {
                    val slides = JSONArray()
                    val scopeClass = androidx.compose.animation.AnimatedContentTransitionScope::class.java
                    val scope = java.lang.reflect.Proxy.newProxyInstance(scopeClass.classLoader, arrayOf(scopeClass)) { proxy, method, rawArguments ->
                        val args = rawArguments.orEmpty()
                        when {
                            method.name == "getInitialState" -> initial
                            method.name == "getTargetState" -> target
                            method.name == "getContentAlignment" -> hostSettings.getValue("contentAlignment").single()
                            method.name.startsWith("slideIntoContainer") || method.name.startsWith("slideOutOfContainer") -> {
                                val offsets = listOf(-1080, -320, -1, 0, 1, 319, 320, 411, 1080)
                                val transform = args[2] as (Int) -> Int
                                slides.put(JSONObject().put("direction", args[0]).put("spec", spec(requireNotNull(args[1])))
                                    .put("inputOffsets", JSONArray(offsets)).put("outputOffsets", JSONArray(offsets.map(transform))))
                                if (method.name.startsWith("slideIntoContainer")) androidx.compose.animation.EnterTransition.None
                                else androidx.compose.animation.ExitTransition.None
                            }
                            method.name == "equals" -> proxy === args.firstOrNull()
                            method.name == "hashCode" -> System.identityHashCode(proxy)
                            method.name == "toString" -> "Navigation transition probe"
                            else -> error("Uncharacterized transition scope call: ${method.name}")
                        }
                    }
                    var destination: androidx.navigation.NavDestination? = if (name.contains("Enter") || name == "enterTransition") target.destination else initial.destination
                    var result: Any? = null
                    while (destination != null && result == null) {
                        assertNull("Destination size transforms require characterization", optionalField(destination, "sizeTransform"))
                        val callback = optionalField(destination, name) as? ((Any) -> Any?)
                        if (callback != null) {
                            while (slides.length() > 0) slides.remove(0)
                            result = callback(scope)
                        }
                        destination = destination.parent
                    }
                    if (result == null) {
                        while (slides.length() > 0) slides.remove(0)
                        result = (candidates.single() as (Any) -> Any).invoke(scope)
                    }
                    val data = requireNotNull(field(requireNotNull(result), "data"))
                    val fade = field(data, "fade")
                    for (other in listOf("slide", "changeSize", "scale")) assertNull("Unexpected direct transition $other", field(data, other))
                    assertTrue((field(data, "effectsMap") as Map<*, *>).isEmpty())
                    val contract = JSONObject().put("slides", slides).put("hold", field(data, "hold"))
                        .put("fade", if (fade == null) JSONObject.NULL else JSONObject()
                            .put("alpha", field(fade, "alpha")).put("spec", spec(requireNotNull(field(fade, "animationSpec"))))).toString()
                    variants[contract] = (variants[contract] ?: 0) + 1
                    assignments.update("${initial.id}|${target.id}|$contract\n".toByteArray(Charsets.UTF_8))
                }
                observe("transition-$name", JSONObject().put("pairs", pairs.size)
                    .put("assignmentDigest", assignments.digest().joinToString("") { "%02x".format(it) })
                    .put("variants", JSONArray(variants.toSortedMap().map { (contract, count) ->
                        JSONObject().put("contract", JSONObject(contract)).put("pairs", count)
                    })))
            }
        }
    }

    @Test fun emptyPreviewDestinationContract() = nativeGraph(true) { controller, _ ->
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        try {
            instrumentation.runOnMainSync {
                FilePreviewHolder.currentItem = null
                FilePreviewHolder.fileBrowserViewModel = null
                controller.navigate(Routes.FILE_PREVIEW)
            }
            screen("preview-empty-destination", controller)
            instrumentation.runOnMainSync {
                observe("preview-empty-holder", JSONObject().put("item", FilePreviewHolder.currentItem != null)
                    .put("browser", FilePreviewHolder.fileBrowserViewModel != null))
            }
            instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
            screen("preview-empty-system-back", controller)
        } finally {
            instrumentation.runOnMainSync {
                FilePreviewHolder.currentItem = priorItem
                FilePreviewHolder.fileBrowserViewModel = priorBrowser
            }
        }
    }

    @Test fun remainingStaticDestinationsAndBack() = nativeGraph(true) { controller, _ ->
        instrumentation.runOnMainSync { controller.navigate(Routes.AGENT_LOOP_MODELS) }
        screen("static-legacy-from-home", controller)
        instrumentation.runOnMainSync { assertEquals(Routes.SESSION_LIST, controller.currentDestination?.route) }
        instrumentation.runOnMainSync { controller.navigate(Routes.SETTINGS) }
        awaitSettled(controller)
        instrumentation.runOnMainSync { controller.navigate(Routes.AGENT_LOOP_MODELS) }
        ui.waitUntil(5_000) { ui.onAllNodesWithText(instrumentation.targetContext.getString(com.usesenko.app.R.string.plan_details_unavailable)).fetchSemanticsNodes().isNotEmpty() }
        screen("static-legacy-from-settings", controller)
        instrumentation.runOnMainSync { assertEquals(Routes.SETTINGS, controller.currentDestination?.route) }
        ui.onNodeWithContentDescription("Back").performClick()
        screen("static-legacy-settings-back", controller)
        val routes = linkedMapOf("onboarding-models" to Routes.ONBOARDING_MODELS,
            "system-permissions" to Routes.SYSTEM_PERMISSIONS)
        for ((name, route) in routes) {
            instrumentation.runOnMainSync { controller.navigate(route) }
            screen("static-$name", controller)
            ui.onNodeWithContentDescription("Back").performClick()
            screen("static-$name-back", controller)
        }
    }

    @Test fun backupHistorySelectedRecordBindings() {
        val historyClass = com.usesenko.app.backup.BackupHistory::class.java
        val singleton = historyClass.getDeclaredField("instance").apply { isAccessible = true }
        val previous = singleton.get(null)
        lateinit var history: com.usesenko.app.backup.BackupHistory
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        try {
            nativeGraph(true, prepare = { context, _, _ ->
                history = historyClass.getDeclaredConstructor(Context::class.java).apply { isAccessible = true }.newInstance(context)
                val storeGetter = historyClass.declaredMethods.singleOrNull { it.name == "getStoreFile" && it.parameterCount == 0 }
                val store = (if (storeGetter != null) storeGetter.apply { isAccessible = true }.invoke(history)
                    else historyClass.getDeclaredField("storeFile").apply { isAccessible = true }.get(history)) as File
                assertTrue("Backup history must belong to this fixture", store.canonicalPath.startsWith(context.filesDir.canonicalPath + File.separator))
                singleton.set(null, history)
                // Fixed future dates keep retention independent of the device clock. No backup runs.
                val selected = com.usesenko.app.backup.BackupHistory.Record(
                    id = "selected-history", backupId = "selected-backup", startedAt = 4_070_908_800_000L,
                    finishedAt = 4_070_908_812_000L, status = com.usesenko.app.backup.BackupHistory.Status.COMPLETED_WITH_ISSUES,
                    totalBytes = 2048, skippedFiles = 1, packageName = "Selected package.senko",
                    skippedEntries = listOf(com.usesenko.app.backup.BackupHistory.SkippedEntry("large-fixture.bin", 4096, "Fixture skip reason")),
                    destinations = listOf(com.usesenko.app.backup.BackupHistory.DestinationOutcome("Selected destination", true, path = "/fixture/selected")),
                    log = listOf(com.usesenko.app.backup.BackupHistory.LogEntry(4_070_908_805_000L, "Selected history log")),
                )
                history.upsert(selected.copy(id = "earlier-history", backupId = "earlier-backup", packageName = "Earlier package.senko",
                    startedAt = selected.startedAt - 60_000, log = emptyList(), skippedEntries = emptyList(), skippedFiles = 0))
                history.upsert(selected)
                assertEquals(setOf("selected-history", "earlier-history"), history.records().map { it.id }.toSet())
            }) { controller, context ->
                instrumentation.runOnMainSync { controller.navigate("${Routes.BACKUP_HISTORY_DETAIL}/selected-history") }
                screen("backup-selected-detail", controller)
                routeArguments("backup-selected-arguments", controller)
                ui.onNodeWithText("Selected history log").assertExists()
                activateRow("Files excluded")
                screen("backup-selected-skipped", controller)
                Thread.sleep(500)
                observe("backup-skipped-external", JSONObject().put("intents", JSONArray(externalLaunches.map { intent ->
                    val extras = JSONObject()
                    intent.extras?.keySet()?.sorted()?.forEach { key ->
                        @Suppress("DEPRECATION") val value = intent.extras?.get(key)
                        extras.put(key, value?.toString()?.replace(context.cacheDir.parentFile!!.path, "<fixture>") ?: JSONObject.NULL)
                    }
                    JSONObject().put("component", intent.component?.className ?: JSONObject.NULL)
                        .put("action", intent.action ?: JSONObject.NULL).put("extras", extras)
                })).put("previewItem", FilePreviewHolder.currentItem?.name ?: JSONObject.NULL))
                ui.onNodeWithContentDescription("Back").performClick()
                screen("backup-selected-back", controller)
                instrumentation.runOnMainSync { controller.navigate("${Routes.BACKUP_HISTORY_DETAIL}/missing-history") }
                screen("backup-missing-detail", controller)
                observe("backup-history-preserved", JSONObject().put("ids", JSONArray(history.records().map { it.id }.sorted())))
                instrumentation.runOnMainSync { controller.navigate("${Routes.BACKUP_HISTORY_DETAIL}/selected-history") }
                awaitSettled(controller)
                ui.onNodeWithContentDescription("Remove Record").performClick()
                screen("backup-selected-remove", controller)
                observe("backup-history-before-confirm", JSONObject().put("ids", JSONArray(history.records().map { it.id }.sorted())))
                ui.onNodeWithText("Cancel").performClick()
                screen("backup-remove-cancelled", controller)
                ui.onNodeWithContentDescription("Remove Record").performClick()
                ui.onNodeWithText("Remove Record").performClick()
                screen("backup-remove-confirmed", controller)
                assertEquals(listOf("earlier-history"), history.records().map { it.id })
                observe("backup-history-after-remove", JSONObject().put("ids", JSONArray(history.records().map { it.id }.sorted())))
            }
        } finally {
            singleton.set(null, previous)
            FilePreviewHolder.currentItem = priorItem
            FilePreviewHolder.fileBrowserViewModel = priorBrowser
        }
    }

    @Test fun scheduledSelectedTaskAndRunBindings() {
        val selected = "navigation-selected-task"
        val decoy = "navigation-earlier-task"
        val session = "99999999-9999-4999-8999-999999999999"
        var store: com.usesenko.app.scheduled.ScheduledTaskStore? = null
        val created = mutableSetOf<String>()
        try {
            nativeGraph(true, prepare = { _, db, _ ->
                kotlinx.coroutines.runBlocking {
                    db.chatDao().insertSession(com.usesenko.app.data.db.ChatSessionEntity(session, "Selected task chat", "fixture", 1_700_000_000_000L, 1_700_000_000_000L))
                }
            }) { controller, _ ->
                try {
                    instrumentation.runOnMainSync { controller.navigate(Routes.SCHEDULED_TASKS) }
                    awaitSettled(controller)
                    instrumentation.runOnMainSync {
                        val stores = controller.currentBackStack.value.map { it.viewModelStore } + ui.activity.viewModelStore
                        val models = stores.flatMap { owner -> owner.keys().mapNotNull { owner[it] } }
                            .filterIsInstance<com.usesenko.app.ui.scheduled.ScheduledTasksViewModel>().distinct()
                        assertEquals("One scheduled task ViewModel must own this screen", 1, models.size)
                        val model = models.single()
                        val manager = model.javaClass.getDeclaredField("manager").apply { isAccessible = true }.get(model)
                            as com.usesenko.app.scheduled.ScheduledTaskManager
                        store = manager.store()
                    }
                    val ownedStore = requireNotNull(store)
                    val task = com.usesenko.app.scheduled.ScheduledTask(id = selected, label = "Selected task", timeOfDayHour = 10,
                        timeOfDayMinute = 25, repeatMode = com.usesenko.app.scheduled.ScheduledRepeatMode.DAILY,
                        prompt = "Selected task prompt", enabled = false, createdAt = 1_700_000_000_000L,
                        runHistory = listOf(com.usesenko.app.scheduled.ScheduledRun(1_700_000_030_000L, session, "Selected run preview", true)))
                    for (seed in listOf(task.copy(id = decoy, label = "Earlier task", prompt = "Earlier prompt", runHistory = emptyList()), task)) {
                        assertNull("Only new fixture task IDs may be inserted", ownedStore.get(seed.id))
                        created.add(seed.id)
                        ownedStore.upsert(seed)
                    }
                    ui.waitUntil(5_000) { ui.onAllNodesWithText("Selected task").fetchSemanticsNodes().isNotEmpty() }
                    activateRow("Selected task")
                    screen("scheduled-selected-row", controller)
                    routeArguments("scheduled-selected-row-arguments", controller)
                    ui.onNodeWithContentDescription("Back").performClick()
                    awaitSettled(controller)
                    instrumentation.runOnMainSync { controller.navigate(Routes.scheduledTaskEdit(selected)) }
                    screen("scheduled-selected-editor", controller)
                    routeArguments("scheduled-selected-editor-arguments", controller)
                    ui.onNodeWithText("Selected task prompt").assertExists()
                    ui.onNodeWithContentDescription("Back").performClick()
                    awaitSettled(controller)
                    instrumentation.runOnMainSync { controller.navigate(Routes.scheduledTaskRuns(selected)) }
                    screen("scheduled-selected-runs", controller)
                    routeArguments("scheduled-selected-runs-arguments", controller)
                    ui.onNodeWithText("Selected run preview").assertExists()
                    activateRow("Selected run preview")
                    screen("scheduled-run-chat", controller)
                    routeArguments("scheduled-run-chat-arguments", controller)
                    instrumentation.runOnMainSync { controller.popBackStack(Routes.SCHEDULED_TASKS, false) }
                    awaitSettled(controller)
                    instrumentation.runOnMainSync { controller.navigate(Routes.scheduledTaskEdit("navigation-missing-task")) }
                    screen("scheduled-missing-editor", controller)
                    observe("scheduled-fixtures-unchanged", JSONObject().put("selected", ownedStore.get(selected)!!.toJson())
                        .put("decoy", ownedStore.get(decoy)!!.toJson()))
                } finally {
                    created.forEach { store?.delete(it) }
                    created.clear()
                }
            }
        } finally { created.forEach { store?.delete(it) } }
    }

    @Test fun selectedVoiceServiceBindings() = nativeGraph(true, prepare = { _, _, repo ->
        val selected = seedProvider(repo).providerInstanceId
        for ((id, label, input, output) in listOf(
            listOf("fixture-transcription", "Selected transcription", "audio", "text"),
            listOf("fixture-speech", "Selected speech", "text", "audio"),
        )) {
            repo.addEntry(com.usesenko.app.data.model.ModelEntry(selected,
                com.usesenko.app.data.model.LLMModel(id, label, "Fixture", inputModalities = listOf(input), outputModalities = listOf(output)),
                isCustom = true, uuid = id))
        }
    }) { controller, _ ->
        instrumentation.runOnMainSync { controller.navigate(Routes.shadowVoiceDetail("55555555-5555-4555-8555-555555555555")) }
        screen("voice-selected-service", controller)
        routeArguments("voice-selected-service-arguments", controller)
        ui.onNodeWithText("Selected transcription").assertExists()
        ui.onNodeWithText("Selected speech").assertExists()
        ui.onNodeWithContentDescription("Back").performClick()
        screen("voice-selected-back", controller)
    }

    @Test fun rootfsAndMirrorNavigationBindings() = nativeGraph(true, isolateRuntime = true) { controller, _ ->
        instrumentation.runOnMainSync { controller.navigate(Routes.ROOTFS_MANAGEMENT) }
        awaitSettled(controller)
        ui.onNodeWithText("Rootfs Management").assertExists()
        ui.onNodeWithText("Installed").assertExists()
        routeArguments("runtime-rootfs", controller)
        for (category in com.usesenko.app.ui.sandbox.MirrorCategory.entries) {
            activateRow(category.displayName)
            screen("runtime-mirror-${category.key}", controller)
            routeArguments("runtime-mirror-${category.key}-arguments", controller)
            ui.onNodeWithContentDescription("Back").performClick()
            awaitSettled(controller)
            routeArguments("runtime-mirror-${category.key}-back", controller)
        }
        instrumentation.runOnMainSync { controller.navigate(Routes.mirrorCategoryDetail("navigation-invalid-category")) }
        screen("runtime-mirror-invalid", controller)
        instrumentation.runOnMainSync { controller.popBackStack(Routes.ROOTFS_MANAGEMENT, false) }
        awaitSettled(controller)
        ui.onNodeWithContentDescription("Back").performClick()
        screen("runtime-rootfs-back", controller)
    }

    private fun terminalOwners(): Set<com.usesenko.app.sandbox.TerminalSession> {
        val owners = com.usesenko.app.sandbox.TerminalSession::class.java.getDeclaredField("liveSessions")
            .apply { isAccessible = true }.get(null)
        return synchronized(owners) {
            require(owners is Collection<*>) { "Uncharacterized terminal owner collection: ${owners.javaClass.name}" }
            owners.mapNotNull { owner ->
                when (owner) {
                    is com.usesenko.app.sandbox.TerminalSession -> owner
                    is java.lang.ref.WeakReference<*> -> owner.get() as? com.usesenko.app.sandbox.TerminalSession
                    else -> error("Uncharacterized terminal owner: ${owner?.javaClass?.name}")
                }
            }.toSet()
        }
    }

    @Test fun terminalCommandAndEnvironmentBindings() {
        val prior = terminalOwners()
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        val outputPrefix = "NAV:a+b / "
        val command = "printf 'NAV:%s\\n' 'a+b / 日本語'"
        try {
            nativeGraph(true, isolateRuntime = true, isolateTerminals = true) { controller, context ->
                instrumentation.runOnMainSync { controller.navigate(Routes.terminal(initCommand = command)) }
                fun terminalText(): String {
                    var text = ""
                    instrumentation.runOnMainSync {
                        val views = mutableListOf<com.usesenko.app.ui.terminal.canvas.TerminalNativeView>()
                        fun visit(view: android.view.View) {
                            if (view is com.usesenko.app.ui.terminal.canvas.TerminalNativeView) views.add(view)
                            if (view is android.view.ViewGroup) (0 until view.childCount).forEach { visit(view.getChildAt(it)) }
                        }
                        visit(ui.activity.findViewById(android.R.id.content))
                        if (views.size == 1) {
                            val emulator = views.single().javaClass.getDeclaredField("emulator").apply { isAccessible = true }
                                .get(views.single()) as? com.usesenko.app.ui.terminal.emulator.TerminalEmulator
                            if (emulator != null) text = emulator.getSelectedText(0, 0, emulator.cols - 1, emulator.rows - 1)
                        }
                    }
                    return text
                }
                ui.waitUntil(15_000) { terminalText().contains("printf") && terminalText().contains("日") }
                val prefilled = terminalText().lineSequence().filter { it.isNotBlank() }.map { it.trimEnd() }.toList()
                assertFalse("Initial commands are prefilled until Return", prefilled.any { it.trimStart().startsWith(outputPrefix) })
                observe("terminal-command-prefill", JSONObject().put("lines", JSONArray(prefilled)))
                ui.onNodeWithContentDescription("Return").performClick()
                ui.waitUntil(15_000) { terminalText().lineSequence().any { it.trimStart().startsWith(outputPrefix) } }
                val actual = terminalText().lineSequence().single { it.trimStart().startsWith(outputPrefix) }.trim()
                observe("terminal-command-output", JSONObject().put("output", actual))
                screen("terminal-command", controller)
                routeArguments("terminal-command-arguments", controller)
                val owner = (terminalOwners() - prior).single()
                ui.onNodeWithContentDescription("More").performClick()
                screen("terminal-menu", controller)
                ui.onNodeWithText("Device environment").performClick()
                screen("terminal-environment", controller)
                routeArguments("terminal-environment-arguments", controller)
                ui.onNodeWithContentDescription("Back").performClick()
                awaitSettled(controller)
                val returnedOwners = terminalOwners() - prior
                observe("terminal-return-owner", JSONObject().put("same", owner in terminalOwners()).put("running", owner.isRunning)
                    .put("newOwners", returnedOwners.size).put("newRunning", returnedOwners.single().isRunning))
                screen("terminal-return", controller)
                ui.onNodeWithContentDescription("More").performClick()
                ui.onNodeWithText("Browse Files").performClick()
                awaitSettled(controller)
                routeArguments("terminal-files", controller)
                val fileBrowser = FilePreviewHolder.fileBrowserViewModel
                observe("terminal-files-binding", browserBinding(requireNotNull(fileBrowser), context))
                observe("terminal-files-browser", JSONObject().put("provided", fileBrowser != null)
                    .put("currentPath", fileBrowser?.uiState?.value?.currentPath?.substringAfter("/alpine-rootfs") ?: JSONObject.NULL))
                ui.onNodeWithTag("files.close").performClick()
                screen("terminal-files-back", controller)
                val lastOwner = (terminalOwners() - prior).single()
                ui.onNodeWithContentDescription("Close").performClick()
                screen("terminal-close", controller)
                observe("terminal-close-owner", JSONObject().put("retained", lastOwner in terminalOwners()).put("running", lastOwner.isRunning)
                    .put("browserRetained", FilePreviewHolder.fileBrowserViewModel === fileBrowser))
            }
        } finally {
            FilePreviewHolder.currentItem = priorItem
            FilePreviewHolder.fileBrowserViewModel = priorBrowser
        }
    }

    @Test fun terminalSelectedSessionBrowserBinding() {
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        val priorOwners = terminalOwners()
        val selected = "navigation-terminal-selected"
        val ownedDirectories = mutableListOf<File>()
        try {
            nativeGraph(true, isolateRuntime = true, isolateTerminals = true, prepare = { context, _, _ ->
                for (files in listOf(context.filesDir, context.applicationContext.filesDir)) {
                    val directory = File(files, "senko-sessions/$selected")
                    assertFalse("Only new terminal session directories may be seeded", directory.exists())
                    assertTrue(directory.mkdirs())
                    if (files == context.applicationContext.filesDir) ownedDirectories.add(directory)
                    File(directory, "workspace").mkdirs()
                }
            }) { controller, context ->
                instrumentation.runOnMainSync { controller.navigate(Routes.terminal(sessionId = selected)) }
                awaitSettled(controller)
                ui.waitUntil(15_000) { (terminalOwners() - priorOwners).singleOrNull()?.isRunning == true }
                routeArguments("terminal-session-arguments", controller)
                ui.onNodeWithContentDescription("More").performClick()
                ui.onNodeWithText("Browse Files").performClick()
                awaitSettled(controller)
                val browser = requireNotNull(FilePreviewHolder.fileBrowserViewModel)
                observe("terminal-session-browser-binding", browserBinding(browser, context))
                ui.onNodeWithTag("files.close").performClick()
                awaitSettled(controller)
                ui.onNodeWithContentDescription("Close").performClick()
                awaitSettled(controller)
                routeArguments("terminal-session-back", controller)
            }
        } finally {
            FilePreviewHolder.currentItem = priorItem
            FilePreviewHolder.fileBrowserViewModel = priorBrowser
            // nativeGraph owns its context tree; these are the separate
            // application directories used by the fixture's selected session.
            ownedDirectories.filter { it.exists() }.forEach { assertTrue(it.deleteRecursively()) }
        }
    }

    private fun <T : Any> rememberedInstances(type: Class<T>): List<T> {
        val found = java.util.Collections.newSetFromMap(java.util.IdentityHashMap<T, Boolean>())
        instrumentation.runOnMainSync {
            val root = ui.activity.findViewById<android.view.ViewGroup>(android.R.id.content)
            val host = root.getChildAt(0) as androidx.compose.ui.platform.AbstractComposeView
            val composition = androidx.compose.ui.platform.AbstractComposeView::class.java.getDeclaredField("composition")
                .apply { isAccessible = true }.get(host)
            val seen = java.util.Collections.newSetFromMap(java.util.IdentityHashMap<Any, Boolean>())
            fun visit(value: Any?, depth: Int) {
                if (value == null || depth > 20 || seen.size > 30_000 || !seen.add(value)) return
                if (type.isInstance(value)) { found.add(type.cast(value)!!); return }
                if (value is Array<*>) { value.forEach { visit(it, depth + 1) }; return }
                val name = value.javaClass.name
                if (!name.startsWith("androidx.compose.") && !name.startsWith("androidx.navigation.compose.")) return
                for (field in value.javaClass.declaredFields) {
                    if (java.lang.reflect.Modifier.isStatic(field.modifiers) || field.type.isPrimitive) continue
                    val child = runCatching { field.isAccessible = true; field.get(value) }.getOrNull()
                    visit(child, depth + 1)
                }
            }
            visit(composition, 0)
        }
        return found.toList()
    }

    @Test fun selectedChatFileBindings() {
        val session = "navigation-files-selected"
        val decoy = "navigation-files-earlier"
        val ownedDirectories = mutableListOf<File>()
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        try {
            nativeGraph(true, isolateRuntime = true, prepare = { context, _, _ ->
                for ((id, content) in listOf(session to "Selected session file evidence", decoy to "Earlier session file evidence")) {
                    val directory = File(context.applicationContext.filesDir, "senko-sessions/$id")
                    assertFalse("Only newly owned session directories may be seeded", directory.exists())
                    assertTrue(directory.mkdirs())
                    ownedDirectories.add(directory)
                    File(directory, "workspace").mkdirs()
                    File(directory, "workspace/navigation.txt").apply { writeText(content); setLastModified(1_700_000_000_000L) }
                }
            }) { controller, context ->
                instrumentation.runOnMainSync { controller.navigate(Routes.chatFiles(session)) }
                awaitSettled(controller)
                routeArguments("chat-files-selected-arguments", controller)
                val type = com.usesenko.app.ui.sandbox.FileBrowserViewModel::class.java
                fun field(browser: Any, name: String) = type.getDeclaredField(name).apply { isAccessible = true }.get(browser)
                val browsers = rememberedInstances(type).filter { field(it, "sessionId") == session }
                assertEquals("One browser must be bound to the selected session", 1, browsers.size)
                val browser = browsers.single()
                observe("chat-files-browser-binding", browserBinding(browser, context))
                ui.onNodeWithText("workspace").assertExists()
                activateRow("workspace")
                ui.waitUntil(5_000) { ui.onAllNodesWithText("navigation.txt").fetchSemanticsNodes().isNotEmpty() }
                screen("chat-files-selected-workspace", controller)
                activateRow("navigation.txt")
                screen("chat-files-selected-preview", controller)
                ui.onNodeWithText("Selected session file evidence", substring = true).assertExists()
                ui.onNodeWithText("Earlier session file evidence", substring = true).assertDoesNotExist()
                observe("chat-files-preview-browser", JSONObject().put("priorRetained", FilePreviewHolder.fileBrowserViewModel === priorBrowser)
                    .put("selectedBrowser", FilePreviewHolder.fileBrowserViewModel === browser))
                assertSame(priorBrowser, FilePreviewHolder.fileBrowserViewModel)
                ui.onNodeWithContentDescription("Back").performClick()
                screen("chat-files-selected-preview-back", controller)
                assertSame(priorBrowser, FilePreviewHolder.fileBrowserViewModel)
                ui.onNodeWithTag("files.close").performClick()
                screen("chat-files-selected-close", controller)
            }
        } finally {
            FilePreviewHolder.currentItem = priorItem
            FilePreviewHolder.fileBrowserViewModel = priorBrowser
            ownedDirectories.forEach { assertTrue("Owned session files must be removed", it.deleteRecursively()) }
        }
    }

    @Test fun selectedMountedFolderBindings() {
        val app = instrumentation.targetContext.applicationContext as com.usesenko.app.SenkoApp
        val field = app.javaClass.getDeclaredField("mountedFoldersStore").apply { isAccessible = true }
        val previous = field.get(app)
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        try {
            nativeGraph(true, isolateRuntime = true, prepare = { context, _, _ ->
                val storeFile = File(context.filesDir, "fixture-mounts.json")
                val roots = mapOf("content://navigation/selected" to File(context.filesDir, "selected-mount"),
                    "content://navigation/earlier" to File(context.filesDir, "earlier-mount"))
                roots.values.forEach { assertTrue(it.mkdirs()) }
                File(roots.getValue("content://navigation/selected"), "selected.txt").apply {
                    writeText("Selected mounted file evidence"); setLastModified(1_700_000_000_000L)
                }
                File(roots.getValue("content://navigation/earlier"), "earlier.txt").apply {
                    writeText("Earlier mounted file evidence"); setLastModified(1_700_000_000_000L)
                }
                fun makeStore() = com.usesenko.app.data.MountedFoldersStore(
                    storeFile = storeFile, resolve = { roots[it]?.path },
                    sourceName = { if (it.endsWith("selected")) "Selected source" else "Earlier source" },
                    probe = { File(it).isDirectory }, release = {},
                    write = { file, content ->
                        assertEquals("Only the owned mount store may be written", storeFile.canonicalFile, file.canonicalFile)
                        file.writeText(content)
                    },
                )
                val seed = makeStore()
                val ids = kotlinx.coroutines.runBlocking {
                    val earlier = requireNotNull(seed.add("content://navigation/earlier", "Earlier mount"))
                    val selected = requireNotNull(seed.add("content://navigation/selected", "Selected mount"))
                    mapOf(earlier.id to "mounted-earlier", selected.id to "mounted-selected")
                }
                // Use the public store's emitted data format, replacing only fixture IDs/times.
                val data = org.json.JSONTokener(storeFile.readText()).nextValue()
                val rewritten = mutableSetOf<String>()
                fun fix(value: Any?) {
                    when (value) {
                        is JSONObject -> {
                            val id = value.optString("id")
                            if (id in ids) { value.put("id", ids.getValue(id)); value.put("createdAt", 1_700_000_000_000L); rewritten.add(id) }
                            value.keys().forEach { fix(value.get(it)) }
                        }
                        is JSONArray -> (0 until value.length()).forEach { fix(value.get(it)) }
                    }
                }
                fix(data)
                assertEquals(ids.keys, rewritten)
                storeFile.writeText(data.toString())
                val store = makeStore()
                assertEquals(ids.values.toSet(), store.entries.value.map { it.id }.toSet())
                field.set(app, store)
            }) { controller, context ->
                instrumentation.runOnMainSync { controller.navigate(Routes.MOUNTED_FOLDERS) }
                awaitSettled(controller)
                activateRow("Selected mount")
                awaitSettled(controller)
                routeArguments("mounted-selected-detail", controller)
                ui.onNodeWithText("Browse files").assertExists()
                activateRow("Browse files")
                awaitSettled(controller)
                routeArguments("mounted-selected-browser", controller)
                screen("mounted-selected-browser-screen", controller)
                ui.onNodeWithText("selected.txt").assertExists()
                ui.onNodeWithText("earlier.txt").assertDoesNotExist()
                val browser = requireNotNull(FilePreviewHolder.fileBrowserViewModel)
                observe("mounted-browser-binding", browserBinding(browser, context))
                observe("mounted-provided-browser", JSONObject().put("provided", true))
                activateRow("selected.txt")
                screen("mounted-selected-preview", controller)
                ui.onNodeWithText("Selected mounted file evidence", substring = true).assertExists()
                ui.onNodeWithContentDescription("Back").performClick()
                awaitSettled(controller)
                assertSame(browser, FilePreviewHolder.fileBrowserViewModel)
                ui.onNodeWithTag("files.close").performClick()
                routeArguments("mounted-selected-browser-back", controller)
                observe("mounted-browser-after-close", JSONObject().put("retained", FilePreviewHolder.fileBrowserViewModel === browser))
                ui.onNodeWithContentDescription("Back").performClick()
                screen("mounted-selected-detail-back", controller)
            }
        } finally {
            field.set(app, previous)
            FilePreviewHolder.currentItem = priorItem
            FilePreviewHolder.fileBrowserViewModel = priorBrowser
        }
    }

    @Test fun selectedSessionStorageBindings() {
        val app = instrumentation.targetContext.applicationContext as com.usesenko.app.SenkoApp
        val fields = listOf("database", "chatRepository").associateWith { app.javaClass.getDeclaredField(it).apply { isAccessible = true } }
        val previous = fields.mapValues { it.value.get(app) }
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        val selected = "aa00bb00-0000-4000-8000-000000000001"
        val decoy = "aa00bb00-0000-4000-8000-000000000002"
        val ownedApplicationDirectories = mutableListOf<File>()
        var applicationDatabase: AppDatabase? = null
        try {
            nativeGraph(true, isolateRuntime = true, prepare = { context, injectedDatabase, _ ->
                com.usesenko.app.ui.settings.getAppearancePrefs(context).edit()
                    .putInt(com.usesenko.app.ui.settings.KEY_LAUNCH_SESSION, 3).commit()
                val database = Room.inMemoryDatabaseBuilder(context, AppDatabase::class.java).build()
                applicationDatabase = database
                for ((owner, db) in listOf("Application" to database, "Repository" to injectedDatabase)) {
                    kotlinx.coroutines.runBlocking {
                        db.chatDao().insertSession(com.usesenko.app.data.db.ChatSessionEntity(selected, "$owner selected session", "fixture", 1_700_000_000_000L, 1_700_000_000_000L))
                        db.chatDao().insertSession(com.usesenko.app.data.db.ChatSessionEntity(decoy, "$owner earlier session", "fixture", 1_699_999_000_000L, 1_699_999_000_000L))
                    }
                }
                fields.getValue("database").set(app, database)
                fields.getValue("chatRepository").set(app, ChatRepository(database.chatDao()))
                for ((owner, files) in listOf("Application" to context.applicationContext.filesDir, "Fixture" to context.filesDir)) {
                    for ((id, name) in listOf(selected to "selected", decoy to "earlier")) {
                        val directory = File(files, "senko-sessions/$id")
                        assertFalse("Only newly owned session directories may be seeded", directory.exists())
                        assertTrue(directory.mkdirs())
                        if (owner == "Application") ownedApplicationDirectories.add(directory)
                        File(directory, "workspace").mkdirs()
                        File(directory, "workspace/$name.txt").apply {
                            writeText("$owner $name storage evidence"); setLastModified(1_700_000_000_000L)
                        }
                        directory.walkBottomUp().filter { it.isDirectory }.forEach { it.setLastModified(1_700_000_000_000L) }
                    }
                }
            }) { controller, context ->
                instrumentation.runOnMainSync { controller.navigate(Routes.STORAGE) }
                awaitSettled(controller)
                val titles = listOf("Application selected session", "Repository selected session")
                ui.waitUntil(5_000) { titles.any { ui.onAllNodesWithText(it).fetchSemanticsNodes().isNotEmpty() } }
                val title = titles.single { ui.onAllNodesWithText(it).fetchSemanticsNodes().isNotEmpty() }
                observe("storage-selected-dao", JSONObject().put("title", title))
                activateRow(title)
                awaitSettled(controller)
                screen("storage-selected-detail", controller)
                routeArguments("storage-selected-arguments", controller)
                activateRow("Browse Files")
                awaitSettled(controller)
                routeArguments("storage-selected-browser", controller)
                val browser = requireNotNull(FilePreviewHolder.fileBrowserViewModel)
                observe("storage-browser-binding", browserBinding(browser, context))
                ui.onNodeWithText("workspace").assertExists()
                activateRow("workspace")
                ui.waitUntil(5_000) { ui.onAllNodesWithText("selected.txt").fetchSemanticsNodes().isNotEmpty() }
                ui.onNodeWithText("earlier.txt").assertDoesNotExist()
                screen("storage-selected-files", controller)
                activateRow("selected.txt")
                screen("storage-selected-preview", controller)
                ui.onNodeWithContentDescription("Back").performClick()
                awaitSettled(controller)
                assertSame(browser, FilePreviewHolder.fileBrowserViewModel)
                ui.onNodeWithTag("files.close").performClick()
                awaitSettled(controller)
                routeArguments("storage-selected-browser-back", controller)
                observe("storage-browser-after-close", JSONObject().put("retained", FilePreviewHolder.fileBrowserViewModel === browser))
                ui.onNodeWithContentDescription("Back").performClick()
                awaitSettled(controller)
                routeArguments("storage-selected-detail-back", controller)
            }
        } finally {
            fields.forEach { (name, field) -> field.set(app, previous[name]) }
            applicationDatabase?.close()
            FilePreviewHolder.currentItem = priorItem
            FilePreviewHolder.fileBrowserViewModel = priorBrowser
            ownedApplicationDirectories.forEach { assertTrue("Owned application session files must be removed", it.deleteRecursively()) }
        }
    }

    @Test fun catalogRouteAndBack() {
        lateinit var skills: SkillRepository
        nativeGraph(true, prepareContent = { repository, _ -> skills = requireNotNull(repository) }) { controller, context ->
            val before = skills.skills.value
            instrumentation.runOnMainSync { controller.navigate(Routes.SKILLS) }
            awaitSettled(controller)
            ui.onNodeWithContentDescription("Add Skill").performClick()
            screen("catalog-add-menu", controller)
            ui.onNodeWithText("Browse skills").performClick()
            awaitSettled(controller)
            ui.onNodeWithContentDescription("Back").assertExists()
            routeArguments("catalog-opened", controller)
            ui.onNodeWithContentDescription("Back").performClick()
            awaitSettled(controller)
            routeArguments("catalog-back", controller)
            assertEquals("Browsing the catalog must not install a skill", before, skills.skills.value)
            observe("catalog-no-install", JSONObject().put("unchanged", before == skills.skills.value))
        }
    }

    @Test fun openAIConnectionRouteAndBack() {
        lateinit var providers: ProviderRepository
        nativeGraph(true, prepare = { _, _, repository -> providers = repository }) { controller, _ ->
            val before = providers.instances.map { it.id }
            instrumentation.runOnMainSync { controller.navigate(Routes.CONNECT_OPENAI) }
            screen("connect-openai", controller)
            routeArguments("connect-openai-arguments", controller)
            observe("connect-openai-external", JSONObject().put("intents", JSONArray(externalLaunches.map { intent ->
                val uri = intent.data
                JSONObject().put("action", intent.action ?: JSONObject.NULL)
                    .put("component", intent.component?.className ?: JSONObject.NULL)
                    .put("scheme", uri?.scheme ?: JSONObject.NULL).put("host", uri?.host ?: JSONObject.NULL)
                    .put("path", uri?.path ?: JSONObject.NULL)
                    .put("queryKeys", JSONArray(if (uri?.isHierarchical == true) uri.queryParameterNames.sorted() else emptyList<String>()))
            })))
            var steps = 0
            while (steps < 4) {
                var stillConnecting = false
                instrumentation.runOnMainSync { stillConnecting = controller.currentDestination?.route == Routes.CONNECT_OPENAI }
                if (!stillConnecting) break
                ui.onNodeWithContentDescription("Back").performClick()
                screen("connect-openai-back-${steps++}", controller)
            }
            instrumentation.runOnMainSync { assertEquals(Routes.SESSION_LIST, controller.currentDestination?.route) }
            assertEquals(before, providers.instances.map { it.id })
            observe("connect-openai-no-save", JSONObject().put("unchanged", before == providers.instances.map { it.id }))
        }
    }

    private fun browserBinding(browser: com.usesenko.app.ui.sandbox.FileBrowserViewModel, context: Context): JSONObject {
        val type = com.usesenko.app.ui.sandbox.FileBrowserViewModel::class.java
        fun field(name: String) = type.getDeclaredField(name).apply { isAccessible = true }.get(browser)
        fun path(file: File): String = file.path.replace(context.filesDir.path, "<fixture-files>")
            .replace(context.applicationContext.filesDir.path, "<app-files>")
        return JSONObject().put("rootPath", path(field("rootPath") as File)).put("rootLabel", field("rootLabel"))
            .put("linuxRootPath", field("linuxRootPath") ?: JSONObject.NULL).put("sessionId", field("sessionId") ?: JSONObject.NULL)
            .put("displayLinuxPrefix", field("displayLinuxPrefix") ?: JSONObject.NULL)
            .put("contextFiles", (field("appContext") as? Context)?.filesDir?.let(::path) ?: JSONObject.NULL)
            .put("initialRelativePath", field("initialRelativePath"))
            .put("currentPath", path(File(browser.uiState.value.currentPath)))
    }

    @Test fun htmlPreviewRemainsPendingWithoutActivity() {
        val coordinator = com.usesenko.app.deeplink.DeepLinkCoordinator
        val previous = coordinator.pendingHtmlPreview.value
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        val session = "bb00cc00-0000-4000-8000-000000000001"
        var directory: File? = null
        try {
            coordinator.consumePendingHtmlPreview()
            nativeGraph(true, isolateRuntime = true, prepare = { context, _, _ ->
                val owned = File(context.applicationContext.filesDir, "senko-sessions/$session")
                assertFalse("Only new HTML fixture paths may be seeded", owned.exists())
                assertTrue(owned.mkdirs())
                directory = owned
                File(owned, "workspace").mkdirs()
                File(owned, "workspace/navigation.html").writeText("<!doctype html><title>Selected HTML</title><p>Selected HTML evidence</p>")
            }) { controller, context ->
                instrumentation.runOnMainSync {
                    coordinator.setPendingHtmlPreview(session, "/var/senko/workspace/navigation.html", "Selected HTML")
                }
                val deadline = android.os.SystemClock.elapsedRealtime() + 5_000
                while (coordinator.pendingHtmlPreview.value != null && android.os.SystemClock.elapsedRealtime() < deadline) Thread.sleep(50)
                assertNotNull("The standalone graph leaves Activity-owned HTML delivery pending", coordinator.pendingHtmlPreview.value)
                screen("html-coordinator-delivery", controller)
                observe("html-coordinator-state", JSONObject().put("pending", coordinator.pendingHtmlPreview.value != null)
                    .put("previewName", FilePreviewHolder.currentItem?.name ?: JSONObject.NULL)
                    .put("browserUnchanged", FilePreviewHolder.fileBrowserViewModel === priorBrowser)
                    .put("intents", JSONArray(externalLaunches.map { intent ->
                        val extras = JSONObject()
                        intent.extras?.keySet()?.sorted()?.forEach { key ->
                            @Suppress("DEPRECATION") val value = intent.extras?.get(key)
                            extras.put(key, value?.toString()?.replace(context.cacheDir.parentFile!!.path, "<fixture>")
                                ?.replace(context.applicationContext.filesDir.path, "<app-files>") ?: JSONObject.NULL)
                        }
                        JSONObject().put("component", intent.component?.className ?: JSONObject.NULL)
                            .put("action", intent.action ?: JSONObject.NULL).put("extras", extras)
                    })))
            }
        } finally {
            coordinator.consumePendingHtmlPreview()
            if (previous != null) coordinator.setPendingHtmlPreview(previous.sessionId, previous.resourcePath, previous.title)
            FilePreviewHolder.currentItem = priorItem
            FilePreviewHolder.fileBrowserViewModel = priorBrowser
            directory?.let { assertTrue("Owned HTML fixture must be removed", it.deleteRecursively()) }
        }
    }

    @Test fun sharedFolderBrowserBindings() {
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        try {
            nativeGraph(true, isolateRuntime = true) { controller, context ->
                instrumentation.runOnMainSync { controller.navigate(Routes.SHARED_FOLDERS) }
                awaitSettled(controller)
                for (entry in com.usesenko.app.ui.settings.SharedFolderRegistry.entries) {
                    activateRow(context.getString(entry.nameRes))
                    awaitSettled(controller)
                    routeArguments("shared-browser-${entry.id}-detail", controller)
                    activateRow("Browse files")
                    awaitSettled(controller)
                    routeArguments("shared-browser-${entry.id}-browser", controller)
                    val browser = requireNotNull(FilePreviewHolder.fileBrowserViewModel)
                    observe("shared-browser-${entry.id}-binding", browserBinding(browser, context))
                    observe("shared-browser-${entry.id}-registry", JSONObject().put("id", entry.id)
                        .put("label", context.getString(entry.nameRes)).put("linuxPath", entry.linuxPath).put("writable", entry.writable))
                    ui.onNodeWithTag("files.close").performClick()
                    awaitSettled(controller)
                    routeArguments("shared-browser-${entry.id}-browser-back", controller)
                    ui.onNodeWithContentDescription("Back").performClick()
                    awaitSettled(controller)
                }
                ui.onNodeWithContentDescription("Back").performClick()
                screen("shared-browsers-back", controller)
            }
        } finally {
            FilePreviewHolder.currentItem = priorItem
            FilePreviewHolder.fileBrowserViewModel = priorBrowser
        }
    }

    @Test fun localModelNavigationBindings() {
        val store = com.usesenko.app.provider.local.LocalModelStore
        val statusField = store.javaClass.getDeclaredField("_statuses").apply { isAccessible = true }
        @Suppress("UNCHECKED_CAST")
        val statuses = statusField.get(store) as kotlinx.coroutines.flow.MutableStateFlow<Map<String, com.usesenko.app.provider.local.LocalModelStore.Status>>
        val previous = statuses.value
        val jobsField = store.javaClass.getDeclaredField("jobs").apply { isAccessible = true }
        assertTrue("Navigation checks must not overlap a model download", (jobsField.get(store) as Map<*, *>).isEmpty())
        try {
            for (installedProvider in listOf(false, true)) {
                lateinit var providers: ProviderRepository
                val id = "navigation-local-provider"
                val label = if (installedProvider) "provider" else "entry"
                nativeGraph(true, prepare = { context, _, repository ->
                    assertEquals(
                        "Local-model navigation snapshots require a 2 GB emulator; use the documented fixture configuration",
                        2, com.usesenko.app.provider.local.LocalModelCatalog.deviceMemoryGB(context),
                    )
                    providers = repository
                    seedProvider(repository)
                    if (installedProvider) repository.addInstance(com.usesenko.app.data.model.ProviderInstance(
                        id, "Selected on-device provider", com.usesenko.app.data.model.ProviderType.onDevice,
                        com.usesenko.app.data.model.ProviderCredential.apiKey, createdAt = 123L,
                    ))
                }) { controller, context ->
                    val before = providers.instances.map { it.id }
                    instrumentation.runOnMainSync { controller.navigate(Routes.PROVIDER_LIST) }
                    awaitSettled(controller)
                    activateRow(if (installedProvider) "Selected on-device provider" else context.getString(com.usesenko.app.R.string.local_models_title))
                    screen("local-models-$label", controller)
                    routeArguments("local-models-$label-arguments", controller)
                    ui.onNodeWithText(context.getString(com.usesenko.app.R.string.local_models_intro)).assertExists()
                    ui.onNodeWithContentDescription("Back").performClick()
                    awaitSettled(controller)
                    routeArguments("local-models-$label-back", controller)
                    assertEquals(before, providers.instances.map { it.id })
                    assertTrue((jobsField.get(store) as Map<*, *>).isEmpty())
                    observe("local-models-$label-unchanged", JSONObject().put("providers", before == providers.instances.map { it.id }).put("downloads", 0))
                }
            }
        } finally {
            statuses.value = previous
        }
    }

    private fun pendingStartupTransfer(): com.usesenko.app.ui.chat.ChatViewModelStore.PendingTransfer? =
        com.usesenko.app.ui.chat.ChatViewModelStore::class.java.getDeclaredField("pendingTransfer")
            .apply { isAccessible = true }.get(null) as? com.usesenko.app.ui.chat.ChatViewModelStore.PendingTransfer

    private fun withStartupProbe(block: () -> Unit) {
        val transferField = com.usesenko.app.ui.chat.ChatViewModelStore::class.java.getDeclaredField("pendingTransfer")
            .apply { isAccessible = true }
        val priorTransfer = transferField.get(null)
        fun field(type: Class<*>, name: String) = type.getDeclaredField(name).apply { isAccessible = true }
        val probe = Class.forName("com.usesenko.app.ui.navigation.NavigationStartupProbe")
        @Suppress("UNCHECKED_CAST")
        val requests = field(probe, "navigationRequests").get(null) as MutableList<String>
        val priorRequests = requests.toList()
        val intercept = field(probe, "interceptChat")
        val session = field(probe, "sessionId")
        val priorIntercept = intercept.getBoolean(null)
        val priorSession = session.get(null)
        val beacon = com.usesenko.app.diagnostics.LaunchCycleBeacon::class.java
        val lastCrash = field(beacon, "lastCycleWasCrash")
        val restarts = field(beacon, "lastRestartCount")
        val priorCrash = lastCrash.getBoolean(null)
        val priorRestarts = restarts.getInt(null)
        val safe = field(com.usesenko.app.crash.CrashFrequencyDetector::class.java, "_safeMode").get(null) as java.util.concurrent.atomic.AtomicBoolean
        val priorSafe = safe.get()
        val share = com.usesenko.app.share.ShareCoordinator::class.java
        val buffer = field(share, "buffer")
        val priorBuffer = buffer.get(null)
        @Suppress("UNCHECKED_CAST")
        val version = field(share, "_bufferVersion").get(null) as kotlinx.coroutines.flow.MutableStateFlow<Int>
        val priorVersion = version.value
        val coordinator = com.usesenko.app.deeplink.DeepLinkCoordinator::class.java
        val flows = listOf("_artifact", "_pendingEnvVarCreate", "_pendingLogsTab", "_pendingHtmlPreview", "_pendingChatAction").map {
            @Suppress("UNCHECKED_CAST")
            field(coordinator, it).get(null) as kotlinx.coroutines.flow.MutableStateFlow<Any?>
        }
        val priorFlows = flows.map { it.value }
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        try {
            instrumentation.runOnMainSync {
                transferField.set(null, null)
                requests.clear()
                intercept.setBoolean(null, true); session.set(null, null)
                lastCrash.setBoolean(null, false); restarts.setInt(null, 0); safe.set(false)
                buffer.set(null, null); version.value = 0
                flows.forEach { it.value = null }
                FilePreviewHolder.currentItem = null; FilePreviewHolder.fileBrowserViewModel = null
            }
            block()
        } finally {
            instrumentation.runOnMainSync {
                transferField.set(null, priorTransfer)
                requests.clear(); requests.addAll(priorRequests)
                intercept.setBoolean(null, priorIntercept); session.set(null, priorSession)
                lastCrash.setBoolean(null, priorCrash); restarts.setInt(null, priorRestarts); safe.set(priorSafe)
                buffer.set(null, priorBuffer); version.value = priorVersion
                flows.zip(priorFlows).forEach { (flow, value) -> flow.value = value }
                FilePreviewHolder.currentItem = priorItem; FilePreviewHolder.fileBrowserViewModel = priorBrowser
            }
        }
    }

    private fun startupSnapshot(name: String, controller: NavHostController, recordNavigationRequests: Boolean = false) {
        awaitSettled(controller)
        Thread.sleep(1500)
        fun identity(value: String?): Any {
            if (value == null) return JSONObject.NULL
            return Regex("__new__[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
                .replace(value) { "__new__<uuid>" }
        }
        instrumentation.runOnMainSync {
            val coordinator = com.usesenko.app.deeplink.DeepLinkCoordinator
            val args = JSONObject()
            controller.currentDestination?.arguments?.keys?.sorted()?.forEach { key ->
                @Suppress("DEPRECATION") val value = controller.currentBackStackEntry?.arguments?.get(key)
                args.put(key, if (value is String) identity(value) else value ?: JSONObject.NULL)
            }
            val probe = Class.forName("com.usesenko.app.ui.navigation.NavigationStartupProbe")
            @Suppress("UNCHECKED_CAST")
            val requests = probe.getDeclaredField("navigationRequests").apply { isAccessible = true }.get(null) as List<String>
            val chat = probe.getDeclaredField("sessionId").apply { isAccessible = true }.get(null) as? String
            val share = com.usesenko.app.share.ShareCoordinator::class.java
            val buffer = share.getDeclaredField("buffer").apply { isAccessible = true }.get(null)
            observe("startup-$name", JSONObject().put("route", controller.currentDestination?.route)
                .put("start", identity(controller.graph.startDestinationRoute)).put("arguments", args)
                .put("navigationRequests", if (recordNavigationRequests) JSONArray(requests.map { identity(it) }) else JSONObject.NULL)
                .put("pendingTransfer", pendingStartupTransfer()?.let {
                    JSONObject().put("text", it.inputText).put("target", identity(it.targetId))
                        .put("attachmentCount", it.attachments.size).put("targetsChat", it.targetId == chat)
                } ?: JSONObject.NULL)
                .put("chatInput", identity(chat)).put("stack", JSONArray(controller.currentBackStack.value.map { it.destination.route ?: "<graph>" }))
                .put("chatAction", coordinator.pendingChatAction.value?.action?.name ?: JSONObject.NULL)
                .put("artifact", coordinator.pendingArtifact.value?.let { JSONObject().put("id", it.first).put("hasToken", it.second.isNotBlank()) } ?: JSONObject.NULL)
                .put("env", coordinator.pendingEnvVarCreate.value?.let { JSONObject().put("key", it.key).put("value", it.value).put("note", it.note) } ?: JSONObject.NULL)
                .put("html", coordinator.pendingHtmlPreview.value?.let { JSONObject().put("sessionId", it.sessionId).put("path", it.resourcePath).put("title", it.title) } ?: JSONObject.NULL)
                .put("shareBuffered", buffer != null).put("shareVersion", com.usesenko.app.share.ShareCoordinator.bufferVersion.value)
                .put("externalIntents", JSONArray(externalLaunches.map { it.component?.className ?: it.action ?: "<none>" })))
        }
    }

    private fun startupCase(
        name: String, mode: Int = 3, configured: Boolean = true, sessions: Boolean = false,
        link: com.usesenko.app.deeplink.DeepLinkAction? = null, breaker: String? = null,
        share: String? = null, providerEnabled: Boolean = true, credentials: Boolean = true, backAfter: Boolean = false,
    ) = withStartupProbe {
        val selected = "cc00dd00-0000-4000-8000-000000000001"
        val terminal = link is com.usesenko.app.deeplink.DeepLinkAction.OpenTerminal
        val html = link is com.usesenko.app.deeplink.DeepLinkAction.OpenHtmlPreview
        var htmlDirectory: File? = null
        var restoreCredential: (() -> Unit)? = null
        fun seedShare(context: Context) {
            val directory = com.usesenko.app.share.SharedShareStore.sharedFileDirectory(context)
            assertTrue("Share storage must belong to the private fixture", directory.canonicalPath.startsWith(context.filesDir.canonicalPath + File.separator))
            com.usesenko.app.share.SharedShareStore.savePendingShare(context, com.usesenko.app.share.PendingShare(
                listOf(com.usesenko.app.share.PendingShare.Item(com.usesenko.app.share.PendingShare.Item.Kind.INLINE_TEXT, "Fixture shared text")),
                System.currentTimeMillis(),
            ))
            if (share == "stored") return
            com.usesenko.app.share.ShareCoordinator.processPendingShare(context)
            assertTrue(com.usesenko.app.share.ShareCoordinator.bufferVersion.value > 0)
            if (share == "consumed") {
                val consumed = requireNotNull(com.usesenko.app.share.ShareCoordinator.consumeBuffer(context, onExpired = {}))
                assertEquals("Fixture shared text", consumed.items.single().value)
            }
        }
        try {
            nativeGraph(true, initialDeepLink = link, isolateRuntime = terminal || html, isolateTerminals = terminal,
                prepare = { context, database, providers ->
                    com.usesenko.app.ui.settings.getAppearancePrefs(context).edit().putInt(com.usesenko.app.ui.settings.KEY_LAUNCH_SESSION, mode).commit()
                    context.getSharedPreferences("permission_welcome", 0).edit().putBoolean("completed_v2", true).commit()
                    if (configured) {
                        val entry = seedProvider(providers, enabled = providerEnabled)
                        val previousKey = providers.loadApiKey(entry.providerInstanceId)
                        restoreCredential = {
                            if (previousKey == null) providers.deleteApiKey(entry.providerInstanceId)
                            else providers.saveApiKey(entry.providerInstanceId, previousKey)
                        }
                        if (credentials) providers.saveApiKey(entry.providerInstanceId, "navigation-fixture-key")
                        else providers.deleteApiKey(entry.providerInstanceId)
                        providers.useAsDefault(entry)
                        assertEquals(credentials, providers.loadApiKey(entry.providerInstanceId) != null)
                    }
                    if (sessions) kotlinx.coroutines.runBlocking {
                        val now = System.currentTimeMillis()
                        database.chatDao().insertSession(com.usesenko.app.data.db.ChatSessionEntity(selected, "Selected startup session", "fixture", now - 100_000, now - 1_000))
                    }
                    if (html) {
                        val directory = File(context.applicationContext.filesDir, "senko-sessions/$selected")
                        assertFalse(directory.exists()); assertTrue(directory.mkdirs()); htmlDirectory = directory
                        File(directory, "workspace").mkdirs()
                        File(directory, "workspace/startup.html").writeText("<!doctype html><title>Fixture preview</title>")
                    }
                    fun literal(type: Class<*>, key: String) = type.getDeclaredField(key).apply { isAccessible = true }.get(null) as String
                    if (breaker == "hang") {
                        val type = com.usesenko.app.diagnostics.HangDetector::class.java
                        context.getSharedPreferences(literal(type, "PREFS_NAME"), 0).edit()
                            .putInt(literal(type, "KEY_HANG_COUNT"), 100).putLong(literal(type, "KEY_LAST_HANG_AT"), System.currentTimeMillis()).commit()
                    }
                    if (breaker == "crash") {
                        val type = com.usesenko.app.crash.CrashFrequencyDetector::class.java
                        context.getSharedPreferences(literal(type, "PREFS"), 0).edit()
                            .putLong(literal(type, "KEY_FORCE_HOME_UNTIL"), System.currentTimeMillis() + 600_000).commit()
                    }
                    if (breaker == "cycle") {
                        val type = com.usesenko.app.diagnostics.LaunchCycleBeacon::class.java
                        type.getDeclaredField("lastCycleWasCrash").apply { isAccessible = true }.setBoolean(null, true)
                        type.getDeclaredField("lastRestartCount").apply { isAccessible = true }.setInt(null, 100)
                    }
                    assertEquals(breaker == "hang", com.usesenko.app.diagnostics.HangDetector.shouldForceHomeOnLaunch(context))
                    assertEquals(breaker == "crash", com.usesenko.app.crash.CrashFrequencyDetector.shouldForceHomeOnLaunch(context))
                    assertEquals(breaker == "cycle", com.usesenko.app.diagnostics.LaunchCycleBeacon.shouldForceHomeOnLaunch())
                    if (share in listOf("cold", "stored", "consumed")) seedShare(context)
                }) { controller, context ->
                if (share == "warm") {
                    startupSnapshot("$name-before", controller, link != null)
                    instrumentation.runOnMainSync { seedShare(context) }
                }
                startupSnapshot(name, controller, link != null)
                if (backAfter) {
                    instrumentation.runOnMainSync { assertTrue(controller.popBackStack()) }
                    startupSnapshot("$name-back", controller, link != null)
                }
            }
        } finally {
            restoreCredential?.invoke()
            htmlDirectory?.let { if (it.exists()) assertTrue(it.deleteRecursively()) }
        }
    }

    @Test fun configuredStartupPreferences() {
        for (mode in 0..3) startupCase("configured-empty-$mode", mode = mode)
        startupCase("disabled-empty-new", mode = 2, configured = false)
        startupCase("provider-disabled-new", mode = 2, providerEnabled = false)
        startupCase("provider-no-key-new", mode = 2, credentials = false)
    }

    @Test fun configuredStartupLinks() {
        val id = "cc00dd00-0000-4000-8000-000000000001"
        val actions = listOf(
            "settings" to com.usesenko.app.deeplink.DeepLinkAction.OpenSettingsScreen(Routes.APPEARANCE),
            "permissions" to com.usesenko.app.deeplink.DeepLinkAction.OpenPermissionSettings,
            "session" to com.usesenko.app.deeplink.DeepLinkAction.OpenSession(id),
            "new" to com.usesenko.app.deeplink.DeepLinkAction.NewChat,
            "voice" to com.usesenko.app.deeplink.DeepLinkAction.NewVoiceChat,
            "camera" to com.usesenko.app.deeplink.DeepLinkAction.NewCameraChat,
            "prompt" to com.usesenko.app.deeplink.DeepLinkAction.NewPromptChat("Fixture prompt + 日本語"),
            "task" to com.usesenko.app.deeplink.DeepLinkAction.NewTaskChat(com.usesenko.app.ui.sessions.homeTasks.first().id),
            "artifact" to com.usesenko.app.deeplink.DeepLinkAction.OpenArtifact("fixture-artifact"),
            "share" to com.usesenko.app.deeplink.DeepLinkAction.OpenShare,
            "alarms" to com.usesenko.app.deeplink.DeepLinkAction.OpenAlarmList,
            "env" to com.usesenko.app.deeplink.DeepLinkAction.CreateEnvironmentVariable("NAV_STARTUP_KEY", "fixture value", "fixture note"),
            "html" to com.usesenko.app.deeplink.DeepLinkAction.OpenHtmlPreview(id, "/var/senko/workspace/startup.html", "Fixture preview"),
            "terminal" to com.usesenko.app.deeplink.DeepLinkAction.OpenTerminal("printf 'fixture prefill'"),
            "unknown" to com.usesenko.app.deeplink.DeepLinkAction.Unknown,
        )
        for ((name, action) in actions) startupCase("link-$name", mode = 1, sessions = true, link = action)
    }

    @Test fun startupRecoveryGates() {
        for (breaker in listOf("hang", "crash", "cycle")) {
            startupCase("recovery-$breaker-last", mode = 1, sessions = true, breaker = breaker)
            startupCase("recovery-$breaker-new", mode = 2, breaker = breaker)
        }
    }

    @Test fun startupShareHandoffs() {
        for (configured in listOf(false, true)) for (delivery in listOf("stored", "cold", "warm")) {
            startupCase("share-$configured-$delivery", configured = configured, share = delivery)
        }
    }

    @Test fun hostThemeBackground() {
        for (dark in listOf(false, true)) nativeGraph(false, darkTheme = dark) { controller, _ ->
            instrumentation.runOnMainSync { controller.navigate(Routes.ENV_VARS) }
            awaitSettled(controller)
            instrumentation.runOnMainSync {
                val root = ui.activity.findViewById<android.view.ViewGroup>(android.R.id.content)
                val host = root.getChildAt(0)
                val bitmap = android.graphics.Bitmap.createBitmap(host.width, host.height, android.graphics.Bitmap.Config.ARGB_8888)
                try {
                    bitmap.eraseColor(android.graphics.Color.WHITE)
                    host.draw(android.graphics.Canvas(bitmap))
                    val samples = JSONArray()
                    for (x in listOf(1, host.width / 2, host.width - 2)) for (y in listOf(1, host.height / 2, host.height - 2)) {
                        samples.put(bitmap.getPixel(x, y) == graphBackgroundArgb)
                    }
                    observe("host-background-$dark", JSONObject().put("fillsTheme", samples)
                        .put("darkBackground", android.graphics.Color.red(graphBackgroundArgb) < 128))
                } finally { bitmap.recycle() }
            }
        }
    }

    @Test fun consumedShareStartup() {
        startupCase("consumed-share-home", share = "consumed")
        startupCase("consumed-share-last", mode = 1, sessions = true, share = "consumed")
    }

    @Test fun sharedDraftBackDoesNotReopen() {
        startupCase("share-back", share = "cold", backAfter = true)
    }

    @Test fun draftLinkHelpers() = withStartupProbe {
        fun normalized(value: String) = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}").replace(value, "<uuid>")
        observe("draft-link-helpers", JSONObject()
            .put("prompt", normalized(com.usesenko.app.deeplink.DeepLinkCoordinator.promptDraftRoute("Fixture prompt + 日本語")))
            .put("task", normalized(com.usesenko.app.deeplink.DeepLinkCoordinator.taskDraftRoute(com.usesenko.app.ui.sessions.homeTasks.first().id))))
    }

    @Test fun startupPriority() {
        startupCase("stored-share-link", share = "stored", link = com.usesenko.app.deeplink.DeepLinkAction.OpenShare)
        startupCase("share-over-last", mode = 1, sessions = true, share = "cold")
        startupCase("share-with-recovery", mode = 1, sessions = true, share = "cold", breaker = "hang")
        startupCase("voice-with-recovery", mode = 1, sessions = true, breaker = "hang", link = com.usesenko.app.deeplink.DeepLinkAction.NewVoiceChat)
        startupCase("voice-with-share", mode = 1, sessions = true, share = "cold", link = com.usesenko.app.deeplink.DeepLinkAction.NewVoiceChat)
    }

    private fun chatOwnerIds(): Set<String> {
        val store = com.usesenko.app.ui.chat.ChatViewModelStore
        return synchronized(store) {
            val getter = store.javaClass.declaredMethods.singleOrNull { it.name == "getTable" && it.parameterCount == 0 }
            val table = if (getter != null) getter.apply { isAccessible = true }.invoke(store)
                else store.javaClass.getDeclaredField("table").apply { isAccessible = true }.get(store)
            val values = requireNotNull(table).javaClass.getDeclaredField("values").apply { isAccessible = true }.get(table)
            (values as Map<*, *>).keys.map { it as String }.toSet()
        }
    }

    private fun nativeGraph(
        optionalRepositories: Boolean,
        initialDeepLink: com.usesenko.app.deeplink.DeepLinkAction? = null,
        isolateRuntime: Boolean = false,
        isolateTerminals: Boolean = false,
        darkTheme: Boolean = false,
        prepare: ((Context, AppDatabase, ProviderRepository) -> Unit)? = null,
        prepareContent: ((SkillRepository?, MemoryRepository?) -> Unit)? = null,
        scene: ((NavHostController, Context) -> Unit)? = null,
    ) {
        require(!isolateTerminals || isolateRuntime) { "Terminal fixtures require an owned runtime" }
        val priorTerminalOwners = if (isolateTerminals) terminalOwners() else emptySet()
        val priorChatOwners = chatOwnerIds()
        val identity = "navigation-${UUID.randomUUID()}"
        val names = mutableSetOf<String>()
        val root = File(ui.activity.cacheDir, identity).apply { mkdirs() }
        val databaseDirectory = File(root, "databases").apply { mkdirs() }
        val openedDatabases = java.util.concurrent.CopyOnWriteArrayList<android.database.sqlite.SQLiteDatabase>()
        val english = Configuration(ui.activity.resources.configuration).apply { setLocales(LocaleList.forLanguageTags("en-US")) }
        val localized = ui.activity.createConfigurationContext(english)
        val context = object : ContextWrapper(ui.activity) {
            override fun startActivity(intent: android.content.Intent) { externalLaunches.add(android.content.Intent(intent)) }
            override fun startActivity(intent: android.content.Intent, options: android.os.Bundle?) { externalLaunches.add(android.content.Intent(intent)) }
            override fun getResources() = localized.resources
            override fun getFilesDir() = File(root, "files").apply { mkdirs() }
            override fun getCacheDir() = File(root, "cache").apply { mkdirs() }
            override fun getDatabasePath(name: String): File {
                require(File(name).name == name) { "Fixture database names must be local" }
                return File(databaseDirectory, name)
            }
            override fun databaseList(): Array<String> = databaseDirectory.list()?.toList()?.toTypedArray() ?: emptyArray()
            override fun deleteDatabase(name: String): Boolean =
                android.database.sqlite.SQLiteDatabase.deleteDatabase(getDatabasePath(name))
            override fun openOrCreateDatabase(name: String, mode: Int, factory: android.database.sqlite.SQLiteDatabase.CursorFactory?) =
                openOrCreateDatabase(name, mode, factory, null)
            override fun openOrCreateDatabase(name: String, mode: Int, factory: android.database.sqlite.SQLiteDatabase.CursorFactory?, errorHandler: android.database.DatabaseErrorHandler?): android.database.sqlite.SQLiteDatabase {
                require(mode == Context.MODE_PRIVATE) { "Fixture database mode must be MODE_PRIVATE" }
                return android.database.sqlite.SQLiteDatabase.openOrCreateDatabase(getDatabasePath(name).path, factory, errorHandler)
                    .also(openedDatabases::add)
            }
            override fun getSharedPreferences(name: String, mode: Int) =
                super.getSharedPreferences("$identity-$name", mode).also { names += "$identity-$name" }
        }
        val closeRoomDatabases = mutableListOf<() -> Unit>()
        val rootfsClass = com.usesenko.app.sandbox.RootfsManager::class.java
        val rootfsSingleton = if (isolateRuntime) rootfsClass.getDeclaredField("instance").apply { isAccessible = true } else null
        val priorRootfs = rootfsSingleton?.get(null)
        val sandbox = com.usesenko.app.sandbox.SandboxKernel
        val sandboxFields = if (isolateRuntime) listOf("runtime", "isBooted", "applicationContext").associateWith {
            sandbox.javaClass.getDeclaredField(it).apply { isAccessible = true }
        } else emptyMap()
        val priorSandbox = sandboxFields.mapValues { it.value.get(null) }
        val priorEnvironment = if (isolateRuntime) sandbox.customEnvironment.toMap() else emptyMap()
        val priorMounts = if (isolateRuntime) sandbox.bindMounts.toMap() else emptyMap()
        val mirrors = com.usesenko.app.ui.sandbox.MirrorSpeedTestViewModel
        val mirrorLoaded = if (isolateRuntime) mirrors.javaClass.getDeclaredField("loaded").apply { isAccessible = true } else null
        val priorMirrorLoaded = mirrorLoaded?.get(null)
        val priorMirrorSelected = if (isolateRuntime) mirrors.selectedMirrorId.toMap() else emptyMap()
        val priorMirrorCustom = if (isolateRuntime) mirrors.useCustomMirror.toMap() else emptyMap()
        val priorMirrorResults = if (isolateRuntime) mirrors.results.toMap() else emptyMap()
        var ownedRuntime: com.usesenko.app.sandbox.RustRuntimeKernel? = null
        try {
            if (rootfsSingleton != null) {
                instrumentation.runOnMainSync {
                    mirrorLoaded!!.setBoolean(null, false)
                    mirrors.selectedMirrorId.clear()
                    mirrors.useCustomMirror.clear()
                    mirrors.results.clear()
                }
                val ownedRootfs = rootfsClass.getDeclaredConstructor(Context::class.java).apply { isAccessible = true }
                    .newInstance(context)
                assertTrue("Rootfs must belong to this fixture", ownedRootfs.rootfsDir.canonicalPath.startsWith(context.filesDir.canonicalPath + File.separator))
                rootfsSingleton.set(null, ownedRootfs)
                val runtime = com.usesenko.app.sandbox.RustRuntimeKernel(context)
                assertTrue("Runtime store must belong to this fixture", runtime.directory.canonicalPath.startsWith(context.filesDir.canonicalPath + File.separator))
                ownedRuntime = runtime
                kotlinx.coroutines.runBlocking { runtime.boot() }
                sandboxFields.getValue("runtime").set(null, runtime)
                sandboxFields.getValue("isBooted").setBoolean(null, true)
                sandboxFields.getValue("applicationContext").set(null, context)
                sandbox.customEnvironment.clear()
                sandbox.bindMounts.clear()
            }
            val chats = Room.inMemoryDatabaseBuilder(context, AppDatabase::class.java).build().also { database -> closeRoomDatabases.add(database::close) }
            val providers = Room.inMemoryDatabaseBuilder(context, ProviderDatabase::class.java).build().also { database -> closeRoomDatabases.add(database::close) }
            val chatRepository = ChatRepository(chats.chatDao())
            val providerRepository = ProviderRepository(context, context.getSharedPreferences("providers", 0), providers.providerConfigDao(), false)
            prepare?.invoke(context, chats, providerRepository)
            val env = if (optionalRepositories) EnvVarRepository(context) else null
            val skills = if (optionalRepositories) SkillRepository(context) else null
            val mcp = if (optionalRepositories) MCPRepository(context) else null
            val memory = if (optionalRepositories) MemoryRepository(File(root, "memory").apply { mkdirs() }) else null
            // SQLiteOpenHelper can open getDatabasePath() directly rather than call
            // Context.openOrCreateDatabase(). Track the two repository handles too.
            for (repository in listOfNotNull(skills, mcp)) {
                val getter = repository.javaClass.declaredMethods.singleOrNull { it.name == "getDb" && it.parameterCount == 0 }
                val database = (if (getter != null) getter.apply { isAccessible = true }.invoke(repository)
                    else repository.javaClass.getDeclaredField("db").apply { isAccessible = true }.get(repository)) as android.database.sqlite.SQLiteDatabase
                assertEquals("Repository database must belong to this fixture", databaseDirectory.canonicalFile, File(database.path).canonicalFile.parentFile)
                openedDatabases.add(database)
            }
            prepareContent?.invoke(skills, memory)
            // Preserve the real client behavior but fail its transport locally. In particular,
            // dismissing onboarding must not create a live guest account for this fixture.
            val apiClass = com.usesenko.app.managed.SenkoApiClient::class.java
            val singleton = apiClass.getDeclaredField("instance").apply { isAccessible = true }
            val priorApi = singleton.get(null)
            val offlineHttp = okhttp3.OkHttpClient.Builder().addInterceptor {
                throw java.io.IOException("Navigation fixture is offline")
            }.build()
            val fixtureApi = apiClass.getDeclaredConstructor(Context::class.java).apply { isAccessible = true }.newInstance(context)
            for (field in listOf("http", "mediaHttp")) apiClass.getDeclaredField(field).apply { isAccessible = true }.set(fixtureApi, offlineHttp)
            apiClass.getDeclaredField("session").apply { isAccessible = true }.set(fixtureApi, null)
            singleton.set(null, fixtureApi)
            val shown = mutableStateOf(true)
            val activeController = java.util.concurrent.atomic.AtomicReference<NavHostController>()
            var recomposer: Recomposer? = null
            var compositionHost: androidx.compose.ui.platform.AbstractComposeView? = null
            try {
                ui.activityRule.scenario.onActivity { activity ->
                    val dispatcher = AndroidUiDispatcher.CurrentThread
                    val parent = Recomposer(dispatcher).also { recomposer = it }
                    activity.lifecycleScope.launch(dispatcher) { parent.runRecomposeAndApplyChanges() }
                    activity.setContent(parent = parent) {
                        CompositionLocalProvider(LocalContext provides context, LocalConfiguration provides english) {
                            SenkoTheme(darkTheme = darkTheme) {
                                graphBackgroundArgb = androidx.compose.material3.MaterialTheme.colorScheme.background.toArgb()
                                if (shown.value) {
                                    val controller = rememberNavController()
                                    activeController.set(controller)
                                    AppNavigation(chatRepository, providerRepository, env, skills, mcp, memory, controller, initialDeepLink)
                                }
                            }
                        }
                    }
                    val content = activity.findViewById<android.view.ViewGroup>(android.R.id.content)
                    compositionHost = content.getChildAt(0) as androidx.compose.ui.platform.AbstractComposeView
                }
                val deadline = android.os.SystemClock.elapsedRealtime() + 10_000
                var ready = false
                while (!ready && android.os.SystemClock.elapsedRealtime() < deadline) {
                    instrumentation.runOnMainSync { ready = activeController.get()?.currentDestination != null }
                    if (!ready) Thread.sleep(50)
                }
                assertTrue("Native navigation graph must be ready", ready)
                val mode = if (optionalRepositories) "complete" else "minimal"
                if (scene != null) scene(requireNotNull(activeController.get()), context)
                else instrumentation.runOnMainSync {
                    val controller = requireNotNull(activeController.get())
                    fun routes(graph: NavGraph): List<String> = graph.toList().flatMap {
                        listOf(it.route.orEmpty()) + if (it is NavGraph) routes(it) else emptyList()
                    }
                    observe("graph-$mode", JSONObject().put("start", controller.graph.startDestinationRoute)
                        .put("current", controller.currentDestination?.route)
                        .put("routes", JSONArray(routes(controller.graph).sorted())))
                    fun walk(graph: NavGraph) {
                        graph.toList().sortedBy { it.route }.forEach { destination ->
                            val args = JSONObject()
                            destination.arguments.toSortedMap().forEach { (name, argument) ->
                                args.put(name, JSONObject().put("type", argument.type.name)
                                    .put("nullable", argument.isNullable).put("hasDefault", argument.isDefaultValuePresent)
                                    .put("default", argument.defaultValue ?: JSONObject.NULL))
                            }
                            observe("graph-$mode-${destination.route}", JSONObject()
                                .put("route", destination.route).put("navigator", destination.navigatorName).put("arguments", args))
                            if (destination is NavGraph) walk(destination)
                        }
                    }
                    walk(controller.graph)
                }
            } finally {
                var stillComposed = false
                instrumentation.runOnMainSync {
                    shown.value = false
                    compositionHost?.let { host ->
                        host.disposeComposition()
                        (host.parent as? android.view.ViewGroup)?.removeView(host)
                    }
                    recomposer?.cancel()
                    ui.activity.viewModelStore.clear()
                    for (id in chatOwnerIds() - priorChatOwners) com.usesenko.app.ui.chat.ChatViewModelStore.release(id)
                    assertEquals("Fixture chat ViewModels must be released before closing repositories", priorChatOwners, chatOwnerIds())
                    stillComposed = compositionHost?.hasComposition == true
                }
                singleton.set(null, priorApi)
                offlineHttp.dispatcher.cancelAll()
                offlineHttp.dispatcher.executorService.shutdown()
                offlineHttp.connectionPool.evictAll()
                assertFalse("Owned composition must be disposed before closing repositories", stillComposed)
            }
        } finally {
            var runtimeStopped = ownedRuntime == null
            try {
                if (isolateTerminals) {
                    val ownedTerminals = terminalOwners() - priorTerminalOwners
                    ownedTerminals.forEach { it.stop() }
                    assertTrue("Only fixture terminal sessions may be stopped", terminalOwners().containsAll(priorTerminalOwners))
                    assertTrue("Fixture terminal processes must stop before runtime cleanup", ownedTerminals.none { it.isRunning })
                }
                ownedRuntime?.quiesce()
                runtimeStopped = true
            } finally {
                try {
                    closeRoomDatabases.asReversed().forEach { it() }
                    openedDatabases.distinct().forEach { database -> if (database.isOpen) database.close() }
                } finally {
                    if (isolateRuntime) {
                        instrumentation.runOnMainSync {
                            mirrorLoaded!!.set(null, priorMirrorLoaded)
                            mirrors.selectedMirrorId.clear(); mirrors.selectedMirrorId.putAll(priorMirrorSelected)
                            mirrors.useCustomMirror.clear(); mirrors.useCustomMirror.putAll(priorMirrorCustom)
                            mirrors.results.clear(); mirrors.results.putAll(priorMirrorResults)
                        }
                        sandboxFields.forEach { (name, field) -> field.set(null, priorSandbox[name]) }
                        sandbox.customEnvironment.clear()
                        sandbox.customEnvironment.putAll(priorEnvironment)
                        sandbox.bindMounts.clear()
                        sandbox.bindMounts.putAll(priorMounts)
                    }
                    rootfsSingleton?.set(null, priorRootfs)
                    names.forEach(context::deleteSharedPreferences)
                    if (runtimeStopped) root.deleteRecursively()
                }
            }
        }
    }

    private fun awaitSettled(controller: NavHostController) {
        val deadline = android.os.SystemClock.elapsedRealtime() + 5_000
        var resumed = false
        while (!resumed && android.os.SystemClock.elapsedRealtime() < deadline) {
            instrumentation.runOnMainSync {
                resumed = controller.currentBackStackEntry?.lifecycle?.currentState == androidx.lifecycle.Lifecycle.State.RESUMED
            }
            if (!resumed) Thread.sleep(50)
        }
        assertTrue("Native destination must finish its transition", resumed)
        // Internal retained settings pages can animate without changing the nav entry.
        Thread.sleep(400)
    }

    private fun screen(name: String, controller: NavHostController) {
        awaitSettled(controller)
        instrumentation.runOnMainSync {
            val text = mutableSetOf<String>()
            val descriptions = mutableSetOf<String>()
            val tags = mutableSetOf<String>()
            fun walk(node: androidx.compose.ui.semantics.SemanticsNode) {
                text += node.config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }
                descriptions += node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty()
                node.config.getOrNull(SemanticsProperties.TestTag)?.let(tags::add)
                node.children.forEach(::walk)
            }
            fun visit(view: android.view.View) {
                if (view.javaClass.simpleName == "AndroidComposeView") {
                    val owner = view.javaClass.getMethod("getSemanticsOwner").apply { isAccessible = true }
                        .invoke(view) as androidx.compose.ui.semantics.SemanticsOwner
                    walk(owner.unmergedRootSemanticsNode)
                }
                if (view is android.view.ViewGroup) (0 until view.childCount).forEach { visit(view.getChildAt(it)) }
            }
            android.view.inspector.WindowInspector.getGlobalWindowViews().forEach(::visit)
            val info = instrumentation.targetContext.packageManager.getPackageInfo(instrumentation.targetContext.packageName, 0)
            val version = instrumentation.targetContext.getString(com.usesenko.app.R.string.about_version_format, info.versionName, info.longVersionCode.toString())
            observe(name, JSONObject().put("route", controller.currentDestination?.route)
                .put("backStack", JSONArray(controller.currentBackStack.value.map { it.destination.route ?: "<graph>" }))
                .put("text", JSONArray(text.map { value ->
                    if (value == version) "<app version>" else value
                }.sorted())).put("descriptions", JSONArray(descriptions.sorted()))
                .put("tags", JSONArray(tags.sorted())))
        }
    }

    @Test fun homeAndSettingsSurfaces() = nativeGraph(true) { controller, context ->
        screen("surface-intro", controller)
        ui.onNodeWithText("Skip").performClick()
        ui.waitUntil(5_000) { ui.onAllNodesWithContentDescription(context.getString(com.usesenko.app.R.string.settings_title)).fetchSemanticsNodes().isNotEmpty() }
        ui.waitUntil(5_000) { ui.onAllNodesWithText(context.getString(com.usesenko.app.R.string.home_setup_error)).fetchSemanticsNodes().isNotEmpty() }
        screen("surface-home", controller)
        ui.onNodeWithContentDescription(context.getString(com.usesenko.app.R.string.settings_title)).performClick()
        ui.waitUntil(5_000) { ui.onAllNodesWithText(context.getString(com.usesenko.app.R.string.plan_details_unavailable)).fetchSemanticsNodes().isNotEmpty() }
        screen("surface-settings", controller)
        ui.onNodeWithContentDescription("Back").performClick()
        ui.waitUntil(5_000) { ui.onAllNodesWithText(context.getString(com.usesenko.app.R.string.home_setup_error)).fetchSemanticsNodes().isNotEmpty() }
        screen("surface-settings-back", controller)
    }

    private fun activateRow(label: String) {
        val row = ui.onNode(hasText(label) and hasClickAction())
        row.performScrollTo()
        row.performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.OnClick) { it() }
    }

    @Test fun settingsDestinationsAndBack() = nativeGraph(true) { controller, context ->
        instrumentation.runOnMainSync { controller.navigate(Routes.SETTINGS) }
        fun awaitSettings() {
            ui.waitUntil(5_000) { ui.onAllNodesWithText(context.getString(com.usesenko.app.R.string.plan_details_unavailable)).fetchSemanticsNodes().isNotEmpty() }
            awaitSettled(controller)
        }
        awaitSettings()
        val destinations = linkedMapOf(
            "providers" to "AI connection", "integrations" to "Integrations",
            "appearance" to "Appearance", "chat-preferences" to "Chat preferences",
            "permissions" to "Permissions", "background" to "Background activity",
            "backup" to "Backup & restore", "usage" to "Usage", "about" to "About Senko",
        )
        for ((name, label) in destinations) {
            activateRow(label)
            screen("settings-$name", controller)
            observe("settings-$name-external", JSONObject().put("launches", JSONArray(externalLaunches.map { intent ->
                JSONObject().put("action", intent.action).put("data", intent.dataString ?: JSONObject.NULL)
                    .put("component", intent.component?.flattenToString() ?: JSONObject.NULL).put("flags", intent.flags)
            })))
            val alreadyAtSettings = ui.onAllNodesWithText(context.getString(com.usesenko.app.R.string.plan_details_unavailable)).fetchSemanticsNodes().isNotEmpty()
            if (!alreadyAtSettings) ui.onNodeWithContentDescription("Back").performClick()
            awaitSettings()
            instrumentation.runOnMainSync {
                observe("settings-$name-back", JSONObject().put("route", controller.currentDestination?.route)
                    .put("stack", JSONArray(controller.currentBackStack.value.map { it.destination.route ?: "<graph>" })))
            }
        }
        activateRow("Advanced")
        screen("settings-advanced", controller)
    }

    @Test fun launchPreferenceChoices() = nativeGraph(true) { controller, context ->
        instrumentation.runOnMainSync { controller.navigate(Routes.CHAT_PREFERENCES) }
        awaitSettled(controller)
        val prefs = com.usesenko.app.ui.settings.getAppearancePrefs(context)
        val key = com.usesenko.app.ui.settings.KEY_LAUNCH_SESSION
        observe("launch-choice-default", JSONObject().put("stored", prefs.all[key] ?: JSONObject.NULL))
        for ((name, label) in linkedMapOf("new" to "New Chat", "last" to "Last Session", "home" to "Home", "auto" to "Auto")) {
            activateRow(label)
            Thread.sleep(150)
            instrumentation.runOnMainSync {
                observe("launch-choice-$name", JSONObject().put("stored", prefs.all[key] ?: JSONObject.NULL)
                    .put("route", controller.currentDestination?.route))
            }
        }
    }

    @Test fun advancedSettingsDestinations() = nativeGraph(true) { controller, context ->
        instrumentation.runOnMainSync { controller.navigate(Routes.SETTINGS) }
        awaitSettled(controller)
        activateRow("Advanced")
        val rows = linkedMapOf("models" to "Model groups", "skills" to "Skills", "memory" to "Memory",
            "identity" to "Assistant identity", "mcp" to "Connected services", "environment" to "Environment variables",
            "storage" to "Storage", "shared" to "Shared folders", "mounted" to "External folders", "logs" to "Logs")
        for ((name, label) in rows) {
            activateRow(label)
            screen("advanced-$name", controller)
            ui.onNodeWithContentDescription("Back").performClick()
            awaitSettled(controller)
            screen("advanced-$name-back", controller)
            if (ui.onAllNodesWithText("Advanced settings").fetchSemanticsNodes().isEmpty()) activateRow("Advanced")
        }
    }

    private fun initialLaunch(
        name: String, mode: Int?, recent: Boolean = true, withSessions: Boolean = true,
        ageOverride: Long? = null, link: com.usesenko.app.deeplink.DeepLinkAction? = null, verifyBack: Boolean = false,
        createdAgeOverride: Long? = null,
    ) {
        lateinit var database: AppDatabase
        val first = "11111111-1111-4111-8111-111111111111"
        val second = "22222222-2222-4222-8222-222222222222"
        nativeGraph(true, initialDeepLink = link, prepare = { context, db, _ ->
            database = db
            val appearance = com.usesenko.app.ui.settings.getAppearancePrefs(context)
            if (mode != null) appearance.edit().putInt(com.usesenko.app.ui.settings.KEY_LAUNCH_SESSION, mode).commit()
            else assertFalse(appearance.contains(com.usesenko.app.ui.settings.KEY_LAUNCH_SESSION))
            context.getSharedPreferences("permission_welcome", 0).edit().putBoolean("completed_v2", true).commit()
            if (withSessions) kotlinx.coroutines.runBlocking {
                val now = System.currentTimeMillis()
                for ((id, age) in listOf(first to 7_200_000L, second to (ageOverride ?: if (recent) 30_000L else 3_600_000L))) {
                    db.chatDao().insertSession(com.usesenko.app.data.db.ChatSessionEntity(id, "Fixture $id", "fixture", now - (createdAgeOverride ?: age), now - age))
                }
            }
        }) { controller, _ ->
            awaitSettled(controller)
            Thread.sleep(700)
            val sessions = kotlinx.coroutines.runBlocking { database.chatDao().listSessions() }
            fun identity(id: String?): String = when {
                id == null -> "<none>"
                id == first || id == second -> id
                id.startsWith("__new__") && runCatching {
                    UUID.fromString(id.removePrefix("__new__")).toString() == id.removePrefix("__new__")
                }.getOrDefault(false) -> "__new__<uuid>"
                else -> id
            }
            instrumentation.runOnMainSync {
                val selected = controller.currentBackStackEntry?.arguments?.getString("sessionId")
                observe("initial-$name", JSONObject().put("route", controller.currentDestination?.route)
                    .put("session", identity(selected)).put("persisted", sessions.any { it.id == selected })
                    .put("stack", JSONArray(controller.currentBackStack.value.map { it.destination.route ?: "<graph>" }))
                    .put("sessionIds", JSONArray(sessions.map { identity(it.id) }.sorted())))
            }
            if (verifyBack) {
                instrumentation.runOnMainSync { controller.popBackStack(Routes.SESSION_LIST, false) }
                awaitSettled(controller)
                Thread.sleep(700)
                instrumentation.runOnMainSync {
                    observe("initial-$name-back", JSONObject().put("route", controller.currentDestination?.route)
                        .put("stack", JSONArray(controller.currentBackStack.value.map { it.destination.route ?: "<graph>" })))
                }
            }
        }
    }

    @Test fun launchUnspecifiedPreference() { initialLaunch("unspecified", null) }
    @Test fun launchUnexpectedPreferences() {
        initialLaunch("negative", -1); initialLaunch("large", 27)
        initialLaunch("negative-stale", -1, recent = false); initialLaunch("large-stale", 27, recent = false)
    }
    @Test fun launchAutoUsesRecentUpdate() { initialLaunch("auto-recent-update", 0, createdAgeOverride = 7 * 24 * 60 * 60_000L) }
    @Test fun launchBackDoesNotReopenSession() { initialLaunch("auto-back", 0, verifyBack = true) }
    @Test fun launchHome() { initialLaunch("home", 3) }
    @Test fun launchLastSession() { initialLaunch("last", 1) }
    @Test fun launchNewChat() { initialLaunch("new", 2) }
    @Test fun launchAutoRecent() { initialLaunch("auto-recent", 0) }
    @Test fun launchAutoStale() { initialLaunch("auto-stale", 0, recent = false) }
    @Test fun launchLastWithoutSessions() { initialLaunch("last-empty", 1, withSessions = false) }
    @Test fun launchNewWithoutSessions() { initialLaunch("new-empty", 2, withSessions = false) }

    @Test fun launchAutoBeforeTimeout() { initialLaunch("auto-14-minutes", 0, ageOverride = 14 * 60_000L) }
    @Test fun launchAutoAfterTimeout() { initialLaunch("auto-16-minutes", 0, ageOverride = 16 * 60_000L) }
    @Test fun initialSettingsLink() { initialLaunch("settings-link", 1, link = com.usesenko.app.deeplink.DeepLinkAction.OpenSettingsScreen(Routes.APPEARANCE)) }
    @Test fun initialSessionLink() { initialLaunch("session-link", 1, link = com.usesenko.app.deeplink.DeepLinkAction.OpenSession("11111111-1111-4111-8111-111111111111")) }
    @Test fun initialUnknownLink() { initialLaunch("unknown-link", 1, link = com.usesenko.app.deeplink.DeepLinkAction.Unknown) }
    @Test fun initialPermissionsLink() { initialLaunch("permissions-link", 1, link = com.usesenko.app.deeplink.DeepLinkAction.OpenPermissionSettings) }

    private fun routeArguments(name: String, controller: NavHostController) {
        instrumentation.runOnMainSync {
            val values = JSONObject()
            controller.currentDestination?.arguments?.keys?.sorted()?.forEach { key ->
                @Suppress("DEPRECATION") val value = controller.currentBackStackEntry?.arguments?.get(key)
                values.put(key, value ?: JSONObject.NULL)
            }
            observe(name, JSONObject().put("route", controller.currentDestination?.route).put("arguments", values))
        }
    }

    private fun seedProvider(repo: ProviderRepository, enabled: Boolean = false): com.usesenko.app.data.model.ModelEntry {
        val provider = com.usesenko.app.data.model.ProviderInstance("55555555-5555-4555-8555-555555555555", "Fixture provider",
            com.usesenko.app.data.model.ProviderType.openAI, com.usesenko.app.data.model.ProviderCredential.apiKey,
            isEnabled = enabled, createdAt = 123L, customBaseURL = "https://fixture.invalid/v2", appendV1Suffix = false)
        repo.addInstance(provider.copy(id = "66666666-6666-4666-8666-666666666666", label = "Earlier provider"))
        repo.addInstance(provider)
        repo.addEntry(com.usesenko.app.data.model.ModelEntry(provider.id,
            com.usesenko.app.data.model.LLMModel("earlier-model", "Earlier model", "Fixture"), isCustom = true,
            uuid = "77777777-7777-4777-8777-777777777777"))
        val entry = com.usesenko.app.data.model.ModelEntry(provider.id,
            com.usesenko.app.data.model.LLMModel("fixture-model", "Fixture model", "Fixture"), isCustom = true,
            uuid = "33333333-3333-4333-8333-333333333333")
        repo.addEntry(entry)
        return entry
    }

    @Test fun providerDetailAndModelNavigation() = nativeGraph(true, prepare = { _, _, repo -> seedProvider(repo) }) { controller, _ ->
        instrumentation.runOnMainSync { controller.navigate(Routes.SETTINGS) }
        awaitSettled(controller)
        activateRow("AI connection")
        Thread.sleep(400)
        activateRow("Custom providers")
        screen("provider-list", controller)
        activateRow("Fixture provider")
        screen("provider-detail", controller)
        routeArguments("provider-detail-arguments", controller)
        activateRow("Fixture model")
        screen("provider-model-entry", controller)
        routeArguments("provider-model-entry-arguments", controller)
        ui.onNodeWithText("Cancel").performClick()
        awaitSettled(controller)
        activateRow("Add custom model")
        screen("provider-custom-model", controller)
        routeArguments("provider-custom-model-arguments", controller)
        ui.onNodeWithContentDescription("Back").performClick()
        awaitSettled(controller)
        ui.onNodeWithContentDescription("Back").performClick()
        awaitSettled(controller)
        ui.onNodeWithContentDescription("Add provider").performClick()
        screen("provider-add", controller)
        ui.onNodeWithContentDescription("Back").performClick()
        screen("provider-add-back", controller)
    }

    @Test fun modelGroupAndTaskPickerNavigation() {
        lateinit var repository: ProviderRepository
        nativeGraph(true, prepare = { _, _, repo ->
            repository = repo
            val entry = seedProvider(repo, enabled = true)
            repo.addGroup(com.usesenko.app.data.model.ModelGroup(id = "88888888-8888-4888-8888-888888888888", name = "Earlier group"))
            repo.addGroup(com.usesenko.app.data.model.ModelGroup(id = "44444444-4444-4444-8444-444444444444", name = "Fixture group",
                memberEntryIds = mutableListOf(entry.id)))
        }) { controller, _ ->
            instrumentation.runOnMainSync { controller.navigate(Routes.MODEL_GROUPS) }
            screen("models-groups", controller)
            activateRow("Fixture group")
            screen("models-group-detail", controller)
            routeArguments("models-group-arguments", controller)
            activateRow("Add Models")
            screen("models-group-add", controller)
            routeArguments("models-group-add-arguments", controller)
            ui.onNodeWithContentDescription("Back").performClick()
            awaitSettled(controller)
            ui.onNodeWithContentDescription("Back").performClick()
            awaitSettled(controller)
            activateRow("Add Models")
            screen("models-task-add-models", controller)
            ui.onNodeWithContentDescription("Back").performClick()
            awaitSettled(controller)
            activateRow("Add Groups")
            screen("models-task-add-groups", controller)
            ui.onNodeWithContentDescription("Back").performClick()
            screen("models-task-back", controller)
            observe("models-members-preserved", JSONObject().put("members", JSONArray(repository.group("44444444-4444-4444-8444-444444444444")!!.memberEntryIds)))
        }
    }

    @Test fun memoryFileCallbacksUseSelectedFileAndScope() {
        lateinit var repository: MemoryRepository
        lateinit var memoryRoot: File
        nativeGraph(true, prepare = { context, _, _ ->
            memoryRoot = File(context.cacheDir.parentFile, "memory")
        }, prepareContent = { _, memory ->
            repository = requireNotNull(memory)
            repository.saveFile("GLOBAL.md", "Original global fixture")
            repository.saveFile("fixture note.md", "Original selected fixture")
            repository.saveFile("earlier.md", "Earlier untouched fixture")
            for (name in listOf("GLOBAL.md", "fixture note.md", "earlier.md")) {
                assertTrue(File(memoryRoot, name).setLastModified(1_700_000_000_000L))
            }
        }) { controller, _ ->
            instrumentation.runOnMainSync { controller.navigate(Routes.MEMORY) }
            screen("memory-list", controller)
            ui.onNodeWithTag("memory.file.GLOBAL.md").performClick()
            screen("memory-global", controller)
            routeArguments("memory-global-arguments", controller)
            ui.onNodeWithTag("memory.editor").assertTextContains("Original global fixture")
            ui.onNodeWithTag("memory.editor").performTextReplacement("Updated global fixture")
            ui.onNodeWithTag("memory.save").performClick()
            screen("memory-global-saved", controller)
            assertTrue(File(memoryRoot, "GLOBAL.md").setLastModified(1_700_000_000_000L))
            ui.onNodeWithContentDescription("Back").performClick()
            awaitSettled(controller)
            ui.onNodeWithTag("memory.file.fixture note.md").performClick()
            screen("memory-note", controller)
            routeArguments("memory-note-arguments", controller)
            ui.onNodeWithTag("memory.editor").assertTextContains("Original selected fixture")
            ui.onNodeWithTag("memory.editor").performTextReplacement("Discarded selected fixture")
            ui.onNodeWithContentDescription("Back").performClick()
            screen("memory-note-back", controller)
            observe("memory-persisted-files", JSONObject()
                .put("global", repository.readFile("GLOBAL.md"))
                .put("selected", repository.readFile("fixture note.md"))
                .put("earlier", repository.readFile("earlier.md")))
        }
    }

    @Test fun skillDetailAndFileCallbacksUseSelectedSkill() {
        lateinit var repository: SkillRepository
        var selectedId = ""
        nativeGraph(true, prepareContent = { skills, _ ->
            repository = requireNotNull(skills)
            checkNotNull(repository.importFromContent("---\nname: earlier-fixture\ndescription: Earlier inert fixture\n---\nEarlier text."))
            val selected = checkNotNull(repository.importFromContent("---\nname: selected-fixture\ndescription: Selected inert fixture\n---\nSelected text."))
            selectedId = selected.id
            assertTrue(repository.writeSkillFile(selected.id, "notes/nested.txt", "Nested selected fixture"))
        }) { controller, _ ->
            instrumentation.runOnMainSync { controller.navigate(Routes.SKILLS) }
            screen("skills-list", controller)
            activateRow("selected-fixture")
            screen("skills-selected-detail", controller)
            routeArguments("skills-selected-arguments", controller)
            activateRow("SKILL.md")
            screen("skills-selected-file", controller)
            routeArguments("skills-selected-file-arguments", controller)
            ui.onNodeWithText("Edit").performClick()
            ui.onNode(hasSetTextAction()).assertTextContains("Selected text.", substring = true)
            ui.onNode(hasSetTextAction()).performTextReplacement("---\nname: selected-fixture\ndescription: Selected inert fixture\n---\nUpdated selected text.")
            ui.onNodeWithText("Save").performClick()
            screen("skills-selected-saved", controller)
            observe("skills-selected-persisted", JSONObject().put("content", repository.readSkillFile(selectedId, "SKILL.md")))
            activateRow("notes/nested.txt")
            screen("skills-nested-file", controller)
            routeArguments("skills-nested-file-arguments", controller)
            ui.onNodeWithText("Edit").performClick()
            ui.onNode(hasSetTextAction()).assertTextEquals("Nested selected fixture")
            ui.onNodeWithContentDescription("Back").performClick()
            screen("skills-nested-back", controller)
        }
    }

    @Test fun nestedSettingsCallbacksAndBack() = nativeGraph(true) { controller, _ ->
        instrumentation.runOnMainSync { controller.navigate(Routes.ABOUT) }
        awaitSettled(controller)
        activateRow("Open-source licenses")
        screen("about-licenses", controller)
        ui.onNodeWithContentDescription("Back").performClick()
        screen("about-licenses-back", controller)
        instrumentation.runOnMainSync { controller.navigate(Routes.PERMISSIONS) }
        awaitSettled(controller)
        activateRow("Device access")
        screen("permissions-advanced", controller)
        ui.onNodeWithContentDescription("Back").performClick()
        screen("permissions-advanced-back", controller)
        instrumentation.runOnMainSync { controller.navigate(Routes.SHARED_FOLDERS) }
        awaitSettled(controller)
        activateRow("Skills")
        screen("shared-skills-detail", controller)
        routeArguments("shared-skills-arguments", controller)
        ui.onNodeWithContentDescription("Back").performClick()
        screen("shared-skills-back", controller)
    }

    @Test fun selectedLogRouteReadsOwnedFileAndBack() = nativeGraph(true, prepare = { context, _, _ ->
        val logs = File(context.filesDir, "logs").apply { mkdirs() }
        File(logs, "earlier.log").writeText("Earlier inert log")
        File(logs, "fixture log.txt").writeText("Selected inert log\nSecond fixture row")
    }) { controller, _ ->
        instrumentation.runOnMainSync { controller.navigate(Routes.logDetail("fixture log.txt")) }
        screen("log-selected", controller)
        routeArguments("log-selected-arguments", controller)
        ui.onNodeWithText("Selected inert log").assertExists()
        ui.onNodeWithContentDescription("Back").performClick()
        screen("log-selected-back", controller)
    }

    @Test fun previewDialogConsumesSelectedFileAndSystemBack() = nativeGraph(true) { controller, context ->
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        try {
            val file = File(context.cacheDir, "fixture preview.txt").apply { writeText("Selected preview fixture") }
            instrumentation.runOnMainSync {
                FilePreviewHolder.currentItem = com.usesenko.app.ui.sandbox.FileItem(file, file.name, false, false, file.length())
                FilePreviewHolder.fileBrowserViewModel = null
                controller.navigate(Routes.FILE_PREVIEW)
            }
            screen("preview-selected-dialog", controller)
            ui.onNodeWithText("Selected preview fixture").assertExists()
            instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
            screen("preview-system-back", controller)
            instrumentation.runOnMainSync {
                observe("preview-holder-after-back", JSONObject()
                    .put("item", FilePreviewHolder.currentItem?.name ?: JSONObject.NULL)
                    .put("browser", FilePreviewHolder.fileBrowserViewModel != null))
            }
        } finally {
            instrumentation.runOnMainSync {
                FilePreviewHolder.currentItem = priorItem
                FilePreviewHolder.fileBrowserViewModel = priorBrowser
            }
        }
    }

    @Test fun previewToolbarBackPreservesHolderContract() = nativeGraph(true) { controller, context ->
        val priorItem = FilePreviewHolder.currentItem
        val priorBrowser = FilePreviewHolder.fileBrowserViewModel
        val models = androidx.lifecycle.ViewModelStore()
        lateinit var browser: com.usesenko.app.ui.sandbox.FileBrowserViewModel
        try {
            val root = File(context.cacheDir, "preview-files").apply { mkdirs() }
            val file = File(root, "selected.txt").apply { writeText("Selected toolbar preview") }
            instrumentation.runOnMainSync {
                browser = com.usesenko.app.ui.sandbox.FileBrowserViewModel(root, rootLabel = "Fixture files", appContext = context)
                models.put("fixture", browser)
                FilePreviewHolder.currentItem = com.usesenko.app.ui.sandbox.FileItem(file, file.name, false, false, file.length())
                FilePreviewHolder.fileBrowserViewModel = browser
                controller.navigate(Routes.FILE_PREVIEW)
            }
            screen("preview-toolbar-dialog", controller)
            ui.onNodeWithText("Selected toolbar preview").assertExists()
            ui.onNodeWithTag("preview.back").performClick()
            screen("preview-toolbar-back", controller)
            instrumentation.runOnMainSync {
                assertSame("Toolbar Back must retain the supplied browser", browser, FilePreviewHolder.fileBrowserViewModel)
                observe("preview-holder-after-toolbar-back", JSONObject()
                    .put("item", FilePreviewHolder.currentItem?.name ?: JSONObject.NULL)
                    .put("browser", FilePreviewHolder.fileBrowserViewModel != null))
            }
        } finally {
            instrumentation.runOnMainSync {
                FilePreviewHolder.currentItem = priorItem
                FilePreviewHolder.fileBrowserViewModel = priorBrowser
                models.clear()
            }
        }
    }

    @Test fun homeHistoryOpensSelectedPersistedSession() {
        val selected = "22222222-2222-4222-8222-222222222222"
        nativeGraph(true, prepare = { context, database, _ ->
            context.getSharedPreferences("permission_welcome", 0).edit().putBoolean("completed_v2", true).commit()
            com.usesenko.app.ui.settings.getAppearancePrefs(context).edit()
                .putInt(com.usesenko.app.ui.settings.KEY_LAUNCH_SESSION, 3).commit()
            kotlinx.coroutines.runBlocking {
                val now = 1_700_000_000_000L
                database.chatDao().insertSession(com.usesenko.app.data.db.ChatSessionEntity(
                    "11111111-1111-4111-8111-111111111111", "Earlier history fixture", "fixture", now - 7_200_000, now - 7_200_000))
                database.chatDao().insertSession(com.usesenko.app.data.db.ChatSessionEntity(
                    selected, "Selected history fixture", "fixture", now - 3_600_000, now - 3_600_000))
                for ((id, text) in listOf("11111111-1111-4111-8111-111111111111" to "Earlier chat evidence", selected to "Selected chat evidence")) {
                    val parts = JSONArray().put(JSONObject().put("type", "text").put("value", text)).toString()
                    database.chatDao().insertMessage(com.usesenko.app.data.db.MessageEntity(
                        "message-$id", id, "user", parts, now, sortOrder = 0))
                }
            }
        }) { controller, context ->
            awaitSettled(controller)
            ui.onNodeWithContentDescription(context.getString(com.usesenko.app.R.string.open_history)).performClick()
            ui.waitUntil(5_000) { ui.onAllNodesWithContentDescription(context.getString(com.usesenko.app.R.string.close_history)).fetchSemanticsNodes().isNotEmpty() }
            Thread.sleep(400)
            activateRow("Selected history fixture")
            ui.waitUntil(5_000) { ui.onAllNodesWithTag("chat.detail").fetchSemanticsNodes().isNotEmpty() }
            ui.waitUntil(5_000) { ui.onAllNodesWithText("Selected chat evidence").fetchSemanticsNodes().isNotEmpty() }
            ui.onNodeWithText("Earlier chat evidence").assertDoesNotExist()
            screen("history-selected-chat", controller)
            routeArguments("history-selected-arguments", controller)
            ui.onNodeWithContentDescription("Back").performClick()
            ui.waitUntil(5_000) { ui.onAllNodesWithText(context.getString(com.usesenko.app.R.string.home_setup_error)).fetchSemanticsNodes().isNotEmpty() }
            screen("history-selected-back", controller)
        }
    }

    @Test fun graphWithRequiredRepositories() { nativeGraph(false) }
    @Test fun graphWithAllRepositories() { nativeGraph(true) }
}
