pluginManagement {
    repositories {
        google {
            content {
                includeGroupByRegex("com\\.android.*")
                includeGroupByRegex("com\\.google.*")
                includeGroupByRegex("androidx.*")
            }
        }
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "hidphone"
// The Android counterparts of ios/Packages: plain Kotlin libraries that build and test on the Mac without the SDK.
include(":boardkit", ":framekit", ":agentkit")
// The Android app, and the emulated board that drives an Android emulator (docs/android.md).
include(":app", ":rig")
