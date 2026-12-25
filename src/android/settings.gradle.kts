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

// The build cache is for developer machines, where many checkouts build the
// same sources. CI saves ~/.gradle between builds; storing task output there
// would only grow that archive.
buildCache {
    local {
        isEnabled = System.getenv("CI") == null
    }
}

rootProject.name = "Senko"
include(":app")
