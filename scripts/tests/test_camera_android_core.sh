#!/usr/bin/env bash
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/../.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/senko-camera-android.XXXXXX")"
cat > "$test_dir/settings.gradle.kts" <<'GRADLE'
pluginManagement { repositories { gradlePluginPortal(); mavenCentral() } }
rootProject.name = "camera-core-check"
GRADLE
cat > "$test_dir/build.gradle.kts" <<'GRADLE'
plugins { kotlin("jvm") version "2.1.0" }
repositories { mavenCentral() }
kotlin { jvmToolchain(17) }
val repo = providers.gradleProperty("senkoRepo").get()
kotlin.sourceSets.main {
    kotlin.srcDir("$repo/src/android/app/src/main/java/com/usesenko/app/ui/camera")
    kotlin.include("CameraDraft.kt", "CameraLiveText.kt", "CameraARRuler.kt")
}
kotlin.sourceSets.test {
    kotlin.srcDir("$repo/src/android/app/src/test/java/com/usesenko/app/ui/camera")
}
dependencies { testImplementation("junit:junit:4.13.2") }
GRADLE
bash "$repo_dir/src/android/gradlew" -p "$test_dir" -PsenkoRepo="$repo_dir" test
