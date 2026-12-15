pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
        // The Android voice activity detection library is published only on JitPack.
        maven("https://jitpack.io")
    }
}

rootProject.name = "Senko"
include(":app")
