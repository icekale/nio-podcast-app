plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing is explicit: a release build either has a full keystore from env,
// or opts into debug signing for non-tag/local flows with ALLOW_DEBUG_SIGNING=true
// (or -PallowDebugSigning=true). It never falls back silently.
val releaseStorePath = System.getenv("ANDROID_KEYSTORE_PATH")?.takeIf { it.isNotBlank() }
val allowDebugSigning =
    System.getenv("ALLOW_DEBUG_SIGNING")?.equals("true", ignoreCase = true) == true ||
        (project.findProperty("allowDebugSigning") as? String)?.equals("true", ignoreCase = true) == true
val missingReleaseSecrets = listOf("ANDROID_KEYSTORE_PASSWORD", "ANDROID_KEY_ALIAS", "ANDROID_KEY_PASSWORD")
    .filter { System.getenv(it).isNullOrBlank() }
if (releaseStorePath != null && missingReleaseSecrets.isNotEmpty()) {
    throw GradleException(
        "ANDROID_KEYSTORE_PATH is set but required signing variables are missing: ${missingReleaseSecrets.joinToString()}"
    )
}
val buildingRelease = gradle.startParameter.taskNames.any { it.contains("release", ignoreCase = true) }
if (buildingRelease && releaseStorePath == null && !allowDebugSigning) {
    throw GradleException(
        "Release build is not configured for signing. Set ANDROID_KEYSTORE_PATH, ANDROID_KEYSTORE_PASSWORD, " +
            "ANDROID_KEY_ALIAS and ANDROID_KEY_PASSWORD, or explicitly allow debug signing for local/non-tag builds " +
            "with ALLOW_DEBUG_SIGNING=true (or -PallowDebugSigning=true)."
    )
}

android {
    namespace = "top.k4le.nio_radio"
    compileSdk = flutter.compileSdkVersion
    // ponytail: skip flutter.ndkVersion so sdkmanager does not fetch NDK for Dart/AAR plugins

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "top.k4le.nio_radio"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            // Release keystore comes from env (CI secrets or local shell).
            if (releaseStorePath != null) {
                storeFile = file(releaseStorePath)
                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("ANDROID_KEY_PASSWORD")
            }
            // Some Chinese OEM installers reject V2-only APKs as「安装包损坏」.
            enableV1Signing = true
            enableV2Signing = true
        }
    }

    buildTypes {
        release {
            signingConfig = when {
                releaseStorePath != null -> signingConfigs.getByName("release")
                allowDebugSigning -> signingConfigs.getByName("debug")
                // Leave the keystore unset so AGP fails instead of silently using debug signing.
                else -> signingConfigs.getByName("release")
            }
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
