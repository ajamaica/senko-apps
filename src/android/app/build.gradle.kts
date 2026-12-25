import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
    id("com.google.devtools.ksp")
}

// Build-time values that must not be published. The real properties file stays
// private; only the .example file beside this script, with empty values, is
// public. A build without a value still compiles. Where a value has no
// built-in default below, the app fails at run time the first time it needs
// the missing value.
val customizationProperties = Properties().apply {
    val source = rootProject.file("app/provider-customization.properties")
    if (source.exists()) source.inputStream().use { load(it) }
}

fun customizationValue(key: String): String =
    customizationProperties.getProperty(key, "").replace("\"", "\\\"")

// Firebase values for event pushes, from app/firebase.properties (private, see the
// .example file) or else the environment. Without all four, push stays off.
val firebaseProperties = Properties().apply {
    val source = rootProject.file("app/firebase.properties")
    if (source.exists()) source.inputStream().use { load(it) }
}

fun firebaseValue(key: String): String =
    firebaseProperties.getProperty(key, "").ifBlank { System.getenv(key).orEmpty() }
        .trim().replace("\\", "\\\\").replace("\"", "\\\"")

android {
    namespace = "com.usesenko.app"
    // 36 is needed to compile against the Android 16 live update notification
    // APIs (progress-style and promoted ongoing notifications). The app checks
    // for API level 36 at run time before using them. targetSdk went to 36 at
    // the same time because the store requires it for new releases.
    compileSdk = 36
    // Match the Rust toolchain used by clean CI builds.
    ndkVersion = "28.0.12433566"

    defaultConfig {
        applicationId = "com.usesenko.app"
        minSdk = 26
        targetSdk = 36
        versionCode = 26
        versionName = "2.0.12"

        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        // Public deployment URL only; credentials are provisioned at runtime.
        buildConfigField("String", "SENKO_API_BASE_URL", "\"${customizationValue("SENKO_API_BASE_URL").ifBlank { "https://api.senko.computer" }}\"")

        // Opening of the system prompt that the provider requires on requests
        // signed in with its OAuth credentials. Empty in a public checkout.
        buildConfigField("String", "ANTHROPIC_OAUTH_IDENTIFIER_PROMPT", "\"${customizationValue("ANTHROPIC_OAUTH_IDENTIFIER_PROMPT")}\"")
        // Optional Google Cloud project number for Play Integrity. Blank uses the
        // project linked to the app in Play Console. Public value, not a secret.
        buildConfigField("String", "PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER", "\"${customizationValue("PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER")}\"")
        // Internal build marker (InternalBuild.kt). Unset in store builds.
        // Senko Code has its own availability switch and is included in both.
        buildConfigField("boolean", "SENKO_INTERNAL", (customizationValue("SENKO_INTERNAL_BUILD") == "1").toString())

        for (name in listOf("FCM_PROJECT_ID", "FCM_APP_ID", "FCM_API_KEY", "FCM_SENDER_ID")) {
            buildConfigField("String", name, "\"${firebaseValue("SENKO_$name")}\"")
        }

        ndk {
            abiFilters += listOf("arm64-v8a")
        }

        externalNativeBuild {
            cmake {
                cppFlags += "-std=c++17"
                arguments += "-DANDROID_STL=c++_shared"
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    buildTypes {
        debug {
            // Debug/emulator installs cannot rely on Play-recognized release
            // attestation. Keep their guests and billing isolated from production.
            buildConfigField("String", "SENKO_API_BASE_URL", "\"${customizationValue("SENKO_DEBUG_API_BASE_URL").ifBlank { "https://senko-apple-sandbox-apple-sandbox.up.railway.app" }}\"")
        }
        release {
            isMinifyEnabled = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            // CI signs the unsigned release with the private upload keystore.
            // Never fall back to the automatically generated debug identity.
            signingConfig = null
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    packaging { jniLibs.excludes += setOf("**/libproot*.so", "**/libtalloc*.so", "**/libpty_bridge.so") }
    androidResources {
        noCompress += listOf("tar.gz")
        ignoreAssetsPattern = "!.svn:!.git:!.ds_store:!*.scc:.*:!CVS:!thumbs.db:!picasa.ini:!*~:proot-aarch64"
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }

    // Room's migration test helper loads the exported schemas from the test
    // APK's assets, not from the project folder. The androidTest entry below
    // lists the schema folder as an asset folder so those tests can find them.
    sourceSets {
        // Instrumentation needs the scripted image generator in the debug app,
        // while release JVM tests need the same fixture without shipping it in
        // the release APK. Keep one source rather than a variant-specific copy.
        getByName("debug") {
            java.srcDir("src/sharedTest/java")
        }
        getByName("testRelease") {
            java.srcDir("src/sharedTest/java")
        }
        getByName("main") {
            assets.srcDir(layout.buildDirectory.dir("generated/integrationAssets"))
        }
        // Style token unit tests read /tokens.json (the shared Senko Style 1.0 file) from the classpath.
        getByName("test") {
            resources.srcDir(rootProject.file("../shared/style"))
            // The colour themes (/themes.json), which live in this repository.
            resources.srcDir(rootProject.file("../style"))
        }
        getByName("androidTest") {
            // Senko Docs editor tests read the shared fixtures and templates from the TEST APK.
            assets.srcDirs("$projectDir/schemas", rootProject.file("../shared/docs"))
            // Senko Sheets conformance data, under assets/sheets/ (copySheetsTestAssets).
            assets.srcDir(layout.buildDirectory.dir("generated/sheetsTestAssets"))
            // The shared Slides UI cases, under assets/decks-ui/ (copyDecksTestAssets).
            assets.srcDir(layout.buildDirectory.dir("generated/decksTestAssets"))
            // The shared Videos UI cases, under assets/videos-ui/ (copyVideosTestAssets).
            assets.srcDir(layout.buildDirectory.dir("generated/videosTestAssets"))
            // The shared browser form fixtures, under assets/browser-fixtures/ (copyBrowserTestAssets).
            assets.srcDir(layout.buildDirectory.dir("generated/browserTestAssets"))
        }
    }

    lint {
        // Track existing untranslated camera/onboarding copy without hiding new gaps.
        baseline = file("lint-baseline.xml")
        // The NonNullableMutableLiveData check that ships with this plugin
        // generation throws on Kotlin sources during the release "vital" lint
        // analysis, even in a project with no LiveData, like this one. It fails
        // before the list of disabled checks is read, so disabling the check
        // alone does not help and the whole release-build pass is off. Lint on
        // debug builds is unaffected. Turn this back on once the plugin ships a
        // fixed check.
        checkReleaseBuilds = false
        disable += "NonNullableMutableLiveData"
    }
}

// Room needs an explicit schema folder once schema export is on. The JSON
// files it writes are committed: the migration tests replay them to prove that
// every upgrade, and every downgrade that changes nothing, ends in the schema
// the entities expect.
ksp {
    arg("room.schemaLocation", "$projectDir/schemas")
}

// Share integration definitions and skill instructions across both platforms,
// plus document templates and the shared in-guest MCP CLI payload.
val copyIntegrationResources by tasks.registering(Sync::class) {
    from(rootProject.file("../shared/integrations")) { into("integrations") }
    from(rootProject.file("../shared/docs/templates")) { into("office-templates") }
    // The cl100k_base vocabulary BPETokenizer loads; iOS bundles the same file.
    from(rootProject.file("../ios/Shared/cl100k_base.tiktoken"))
    // Senko Code's syntax colours (CodeSyntaxPalette); iOS bundles the same file.
    from(rootProject.file("../shared/code/ui/syntax-palette.json")) { into("code") }
    // Its keyboard bar and shortcut table (CodeKeyboardBar, CodeShortcuts); iOS bundles the same files.
    from(rootProject.file("../shared/code/ui/keyboard-bar.json")) { into("code") }
    from(rootProject.file("../shared/code/shortcuts/cases.json")) { into("code/shortcuts") }
    from(rootProject.file("../shared/default_mount")) {
        into("default_mount")
        exclude("**/__pycache__/**", "**/*.pyc", "**/.DS_Store")
    }
    into(layout.buildDirectory.dir("generated/integrationAssets"))
}
tasks.matching { it.name.startsWith("merge") && it.name.endsWith("Assets") }
    .configureEach { dependsOn(copyIntegrationResources) }
tasks.named("preBuild") { dependsOn(copyIntegrationResources) }

val validateRuntimeAssets by tasks.registering {
    doLast {
        val seed = file("src/main/assets/alpine-minirootfs.tar.gz")
        check(seed.isFile && seed.length() > 0) {
            "Missing Alpine runtime seed. Run scripts/prepare_android_sandbox.sh before packaging."
        }
    }
}
tasks.matching { it.name.startsWith("merge") && it.name.endsWith("Assets") }
    .configureEach { dependsOn(validateRuntimeAssets) }

// libsenko_core_jni.so: Senko's one Rust library (Videos, Images, Sheets, Docs and Presentations) with every engine's
// JNI shim, built by deps/build_senko_core_android.sh. The APK never ships without it.
val buildCoreNative by tasks.registering {
    description = "Build all variants of the shared Rust core"
}
android.buildTypes.configureEach {
    val buildTypeName = name
    val taskSuffix = buildTypeName.replaceFirstChar { it.uppercaseChar() }
    // Separate packaging directories prevent debug/release builds from overwriting each other.
    val jniOutput = layout.buildDirectory.dir("generated/coreJni/$buildTypeName")
    android.sourceSets.getByName(buildTypeName).jniLibs.srcDir(jniOutput)
    val coreProfile = providers.environmentVariable("SENKO_CORE_PROFILE")
        .orElse(if (isDebuggable) "fast" else "release")
    val buildNative = tasks.register<Exec>("buildCoreNative$taskSuffix") {
        val senkoRoot = rootProject.file("../..").canonicalFile
        workingDir(senkoRoot)
        commandLine("sh", File(senkoRoot, "deps/build_senko_core_android.sh").absolutePath, "aarch64-linux-android")
        environment("ANDROID_NDK_HOME", android.sdkDirectory.resolve("ndk/${android.ndkVersion}").absolutePath)
        environment("SENKO_CORE_PROFILE", coreProfile.get())
        environment("SENKO_CORE_JNI_OUTPUT", jniOutput.get().asFile.absolutePath)
        // Always runs: cargo does its own up-to-date checks.
    }
    // Only packaging reads the library. Locally it is built when the native libraries are merged,
    // so compiling Kotlin and running JVM tests don't run (or queue behind) a core build. CI keeps
    // building it before anything compiles, so a pull request's test run still proves the core
    // builds for Android.
    val coreUsers = if (!providers.environmentVariable("CI").orNull.isNullOrEmpty()) {
        setOf("pre${taskSuffix}Build")
    } else {
        setOf("merge${taskSuffix}JniLibFolders", "merge${taskSuffix}NativeLibs")
    }
    tasks.matching { it.name in coreUsers }.configureEach { dependsOn(buildNative) }
    // The APK never ships without it, whatever ran before.
    tasks.matching { it.name == "package$taskSuffix" || it.name == "package${taskSuffix}Bundle" }.configureEach {
        val coreLibrary = jniOutput.map { it.file("arm64-v8a/libsenko_core_jni.so") }
        doFirst {
            check(coreLibrary.get().asFile.isFile) {
                "libsenko_core_jni.so was not built. Run :app:buildCoreNative$taskSuffix."
            }
        }
    }
    buildCoreNative.configure { dependsOn(buildNative) }
}
// The Sheets conformance data the instrumented tests read, under assets/sheets/ in the test APK.
// Android-test asset merge and lint consume these generated fixtures, never the app's asset source set.
val copySheetsTestAssets by tasks.registering(Sync::class) {
    from(rootProject.file("../shared/sheets")) {
        include("senko-core-abi-cases.json", "files/**", "hostile/**", "structure/**", "numfmt/**", "viewer/**", "reader/**")
    }
    into(layout.buildDirectory.dir("generated/sheetsTestAssets/sheets"))
}


// The shared Slides UI cases the instrumented tests read, under assets/decks-ui/ in the test APK.
val copyDecksTestAssets by tasks.registering(Sync::class) {
    from(rootProject.file("../shared/decks/ui")) { include("*.json") }
    into(layout.buildDirectory.dir("generated/decksTestAssets/decks-ui"))
}

val copyVideosTestAssets by tasks.registering(Sync::class) {
    from(rootProject.file("../shared/videos/ui")) { include("*.json") }
    into(layout.buildDirectory.dir("generated/videosTestAssets/videos-ui"))
}

val copyBrowserTestAssets by tasks.registering(Sync::class) {
    from(rootProject.file("../shared/browser/fixtures")) { include("*.json", "*.html") }
    into(layout.buildDirectory.dir("generated/browserTestAssets/browser-fixtures"))
}
val androidTestAssetProducers = listOf(copySheetsTestAssets, copyDecksTestAssets, copyVideosTestAssets, copyBrowserTestAssets)
// Lint reads the same generated folders as the test APK; merge-only ordering leaves its inputs undeclared.
tasks.matching {
    (it.name.startsWith("merge") && it.name.endsWith("AndroidTestAssets")) ||
        (it.name.contains("AndroidTest") && it.name.contains("lint", ignoreCase = true))
}.configureEach { dependsOn(androidTestAssetProducers) }

// The bashism rule table and its test vectors live once, in the shared folder,
// and are copied in at build time instead of being committed a second time
// here. The iOS app bundles the same two files. The copy runs before every
// asset merge, so both build types package the current files.
val copyBashismRules by tasks.registering(Copy::class) {
    from(rootProject.file("../shared/bashism")) {
        include("bashism_rules.json", "bashism_test_vectors.json")
    }
    into(file("src/main/assets/bashism"))
}
tasks.matching { it.name.startsWith("merge") && it.name.endsWith("Assets") }
    .configureEach { dependsOn(copyBashismRules) }
tasks.named("preBuild") { dependsOn(copyBashismRules) }

// Stages the debug server's manual and an Android reference client into the
// debug-only asset source set, so the debug server can serve them; the iOS
// build does the same in a build phase. The sources live in one place outside
// this module. Only debug asset merges and the debug lint tasks depend on this
// task, and debug assets never reach a release package. The output folder is
// declared so the task reruns when its inputs change and is skipped otherwise.
val stageDebugSkillAssets by tasks.registering(Exec::class) {
    val stagingScript = rootProject.file("../../scripts/gen_debug_skill_android.sh")
    onlyIf { stagingScript.exists() }
    // Declared only when present: Gradle validates declared inputs before it
    // asks whether the task runs, and a checkout without the script must still
    // build.
    if (stagingScript.isFile) inputs.file(stagingScript)
    inputs.files(
        rootProject.file("../../docs/debug-rpc/android.md"),
        rootProject.file("../../docs/debug-rpc/android-curl.md"),
        rootProject.file("../../tools/debug-rpc/senko_rpc_android.py"),
    )
    outputs.dir(file("src/debug/assets/debug-skill"))
    commandLine("bash", stagingScript.absolutePath)
}
tasks.matching { it.name.startsWith("merge") && it.name.endsWith("Assets") && it.name.contains("Debug") }
    .configureEach { dependsOn(stageDebugSkillAssets) }
// Lint reads the debug asset source set too, including when assemble runs in
// the same invocation. Declare its producer instead of relying on task order.
tasks.matching { it.name.contains("Debug") && it.name.contains("lint", ignoreCase = true) }
    .configureEach { dependsOn(stageDebugSkillAssets) }

dependencies {
    implementation("com.android.billingclient:billing-ktx:8.3.0")
    // Proves managed guest accounts come from this Play-distributed app.
    implementation("com.google.android.play:integrity:1.4.0")
    // Event pushes for webhooks. Initialised by hand (PushSetup), without the google-services plugin.
    implementation("com.google.firebase:firebase-messaging:26.0.3")
    // Compose BOM
    val composeBom = platform("androidx.compose:compose-bom:2025.09.00")
    implementation(composeBom)
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")

    // Adaptive list-detail layout for tablets and large windows. The three
    // adaptive artifacts carry their own version because the Compose BOM in
    // use does not manage that group, so a coordinate without a version does
    // not resolve. 1.2.0 and not the next release: the next one requires a
    // higher compileSdk and a newer major Android Gradle plugin, and fails at
    // configuration time. The adaptive-navigation line below is part of this
    // set. A different artifact, the adaptive navigation one built on the
    // newer navigation library, is left out on purpose: it is not stable, and
    // it would mean leaving the navigation library the app uses.
    implementation("androidx.compose.material3:material3-window-size-class")
    implementation("androidx.compose.material3.adaptive:adaptive:1.2.0")
    implementation("androidx.compose.material3.adaptive:adaptive-layout:1.2.0")
    implementation("androidx.compose.material3.adaptive:adaptive-navigation:1.2.0")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    debugImplementation("androidx.compose.ui:ui-tooling")

    // Chat map cards (```map blocks) with OpenFreeMap vector tiles.
    // 13.6.1 = latest stable on Maven Central (2026-09); it builds as-is against
    // compileSdk 36 / AGP 8.9.1, so no step-down was needed. The OpenGL ES
    // variant, not plain `android-sdk`: that one renders with Vulkan, and on a
    // stalled Vulkan driver MapLibre blocks the UI thread while tearing down a
    // map surface (seen as an ANR when scrolling a chat full of map cards on
    // the emulator). GL ES has the broadest support down to minSdk 26.
    implementation("org.maplibre.gl:android-sdk-opengl:13.6.1")

    // Chat chart cards (```chart blocks; weather cards reuse RichChart).
    // 2.1.4 = newest Vico built with Kotlin 2.1 (stdlib 2.1.21) and Compose BOM 2025.05.01, at or
    // below this module's Kotlin 2.1.0 / BOM 2025.09.00. 2.2+ is built with Kotlin 2.2, 3.x with
    // Kotlin 2.3+, which the 2.1.0 compiler can't read reliably. Brings core-ktx 1.16.0 (needs
    // compileSdk 35+) and coroutines 1.10.2 transitively.
    implementation("com.patrykandpatrick.vico:compose:2.1.4")

    // Actual display-feature bounds for the Images workspace.
    implementation("androidx.window:window:1.4.0")

    // Core
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.biometric:biometric:1.1.0")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.7")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    // Process-wide lifecycle owner; an OAuth sign-in manager uses it to
    // notice that the browser tab was dismissed.
    implementation("androidx.lifecycle:lifecycle-process:2.8.7")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.exifinterface:exifinterface:1.3.7")

    // Navigation
    implementation("androidx.navigation:navigation-compose:2.8.5")

    // Room
    implementation("androidx.room:room-runtime:2.6.1")
    implementation("androidx.room:room-ktx:2.6.1")
    ksp("androidx.room:room-compiler:2.6.1")

    // DataStore
    implementation("androidx.datastore:datastore-preferences:1.1.1")

    // Encrypted preferences
    implementation("androidx.security:security-crypto:1.1.0-alpha06")

    // Voice activity detector: a Silero model run with ONNX Runtime, plus
    // WebRTC audio processing. This is the Android build of the library the
    // iOS app uses, by the same author, so both platforms share one model and
    // one set of thresholds. It brings native libraries; only arm64-v8a ships.
    implementation("com.github.helloooideeeeea:RealTimeCutVADLibraryForAndroid:1.0.5@aar")

    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("com.squareup.okhttp3:okhttp-sse:4.12.0")

    // On-device models (provider/local). runtimeOnly on purpose: LiteRT-LM 0.18
    // is compiled with Kotlin 2.4 for Java 21, and this build (Kotlin 2.1,
    // JDK 17) cannot read its classes, so provider/local/LiteRtLm.kt reaches
    // its pinned API by reflection and LiteRtLmApiTest checks every member
    // against this exact version. Bump the two together.
    // kotlin-reflect (2.4) is used only by its reflection ToolSet API and
    // coroutines 1.11 only by its Flow helper; Senko calls neither, so both are
    // excluded to keep the app's stdlib and coroutines versions. Native code is
    // arm64-v8a, 16 KB page aligned.
    runtimeOnly("com.google.ai.edge.litertlm:litertlm-android:0.18.0") {
        exclude(group = "org.jetbrains.kotlin", module = "kotlin-reflect")
        exclude(group = "org.jetbrains.kotlinx", module = "kotlinx-coroutines-android")
    }

    // Kotlinx Serialization
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.7.3")

    // Camera capture and bundled, on-device text recognition.
    implementation("com.google.guava:guava:33.3.1-android")
    implementation("androidx.camera:camera-camera2:1.5.3")
    implementation("androidx.camera:camera-lifecycle:1.5.3")
    implementation("androidx.camera:camera-view:1.5.3")
    implementation("com.google.mlkit:text-recognition:16.0.1")
    // Translate reads signs in scripts the Latin model can't: one bundled model a script.
    implementation("com.google.mlkit:text-recognition-japanese:16.0.1")
    implementation("com.google.mlkit:text-recognition-chinese:16.0.1")
    implementation("com.google.mlkit:text-recognition-korean:16.0.1")
    implementation("com.google.mlkit:text-recognition-devanagari:16.0.1")
    // Live camera modes: MlKitAnalyzer maps results into PreviewView coordinates;
    // bundled labeling and barcode models work offline. Translation uses a
    // per-language model only when it is on the device (Senko's model translates
    // otherwise), and language ID picks the source per line.
    implementation("androidx.camera:camera-mlkit-vision:1.5.3")
    implementation("com.google.mlkit:image-labeling:17.0.9")
    implementation("com.google.mlkit:barcode-scanning:17.3.0")
    implementation("com.google.mlkit:translate:17.0.3")
    implementation("com.google.mlkit:language-id:17.0.6")
    // AR measuring. Declared optional in the manifest and checked at runtime;
    // devices without ARCore fall back to the photo reference ruler.
    implementation("com.google.ar:core:1.56.0")

    // Image loading
    implementation("io.coil-kt:coil-compose:2.7.0")

    // Markdown rendering
    implementation("com.mikepenz:multiplatform-markdown-renderer-android:0.33.0")
    implementation("com.mikepenz:multiplatform-markdown-renderer-m3-android:0.33.0")

    // Custom tabs: the in-app browser used for OAuth
    implementation("androidx.browser:browser:1.8.0")

    // The asset loader serves an installed web app's files under the
    // library's reserved HTTPS host inside the web app activity. Sibling style
    // sheets and scripts then resolve against the page's folder without giving
    // the WebView raw file access.
    implementation("androidx.webkit:webkit:1.12.1")

    // Drag to reorder in lazy lists
    implementation("sh.calvin.reorderable:reorderable:2.4.0")

    // Coroutines
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")

    // Local crash report capture. Core artifact only: no network sender and
    // no network permission. The app's own sender writes reports to its log
    // folder, where the log management screen shows them.
    implementation("ch.acra:acra-core:5.12.0")

    // Shizuku client: access to privileged system services through a helper
    // app the user installs, which runs with shell or root identity. One of
    // the app's guest commands forwards its arguments to those services over
    // the helper's binder. `api` is the binder proxy and the permission flow;
    // `provider` registers the content provider that receives the binder in
    // the app's process.
    //
    // The second helper app that Senko supports needs no library of its own:
    // it implements the same protocol and hands its binder to the same
    // provider, so this client serves both. That helper's own SDK is left out
    // on purpose. It duplicated classes of this one, which fails the
    // duplicate-class check, and it required an incompatible core library and
    // minimum SDK, for no gain.
    implementation("dev.rikka.shizuku:api:13.1.5")
    implementation("dev.rikka.shizuku:provider:13.1.5")

    // JVM unit tests
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.9.0")
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
    testImplementation("org.json:json:20231013")

    // Instrumented (on-device) tests
    // The migration test helper replays the committed schema files to prove
    // that each migration, the no-op downgrade included, ends in the expected
    // schema.
    androidTestImplementation("androidx.room:room-testing:2.6.1")
    // Runner/rules/core/monitor track espresso-core 3.7.0 (below), which needs the 1.7 line.
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test:rules:1.7.0")
    androidTestImplementation("androidx.test:core:1.7.0")
    androidTestImplementation("androidx.test:monitor:1.8.0")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.9.0")
    androidTestImplementation("junit:junit:4.13.2")
    // Compose semantics tests (SlidesFlowTest): createAndroidComposeRule on the real activity.
    androidTestImplementation(platform("androidx.compose:compose-bom:2025.09.00"))
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
    // Espresso 3.5 (the default under Compose's test rule) calls InputManager.getInstance, gone on API 37.
    androidTestImplementation("androidx.test.espresso:espresso-core:3.7.0")
}

// JVM tests read shared case files from src/shared (SlidesSharedCases); declare them as inputs so a JSON-only edit reruns
// the tests. core/target (Rust build output) is excluded.
tasks.withType<Test>().configureEach {
    inputs.files(fileTree(rootProject.file("../shared")) { include("**/*.json"); exclude("core/target/**") })
        .withPathSensitivity(PathSensitivity.RELATIVE).withPropertyName("sharedCases")
    // The Android stubs on the test classpath make kotlinx-coroutines take its Android-only fast loader, which never
    // reads META-INF/services. The full loader finds the tests' stand-in Main (StandInMainDispatcherFactory).
    systemProperty("kotlinx.coroutines.fast.service.loader", "false")
}

// Archive JVM tests execute the real shared Rust codec through its host JNI shim.
val skillArchiveHostOutput = layout.buildDirectory.dir("skillArchiveHost")
val buildSkillArchiveHost by tasks.registering(Exec::class) {
    val senkoRoot = rootProject.file("../..").canonicalFile
    workingDir(senkoRoot)
    commandLine("sh", File(senkoRoot, "deps/build_skill_archive_host.sh").absolutePath)
    environment("JAVA_HOME", System.getProperty("java.home"))
    environment("SENKO_SKILL_HOST_OUTPUT", skillArchiveHostOutput.get().asFile.absolutePath)
}
tasks.withType<Test>().configureEach {
    dependsOn(buildSkillArchiveHost)
    jvmArgs("-Djava.library.path=${skillArchiveHostOutput.get().asFile.absolutePath}")
}

// The crash handler's device tests need a debug-only native helper (src/debug/cpp). CMake builds
// it for the debug configuration only; this keeps it out of a release package even if a stale or
// prebuilt copy is on the native library path.
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.add("**/libsenko_crash_test_signals.so")
    }
}
