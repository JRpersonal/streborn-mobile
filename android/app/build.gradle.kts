import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing with the Play upload key (docs/RELEASING.md). The key comes
// from android/key.properties (local builds) or from the STR_UPLOAD_*
// environment variables (CI); key.properties wins when both exist. Without a
// complete set the release build falls back to the debug key, so CI and
// `flutter run --release` work without any secret. key.properties and every
// keystore file are git-ignored; never commit them.
val keyProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

fun uploadSetting(property: String, env: String): String? =
    (keyProperties.getProperty(property) ?: System.getenv(env))?.takeIf { it.isNotBlank() }

val uploadStoreFile = uploadSetting("storeFile", "STR_UPLOAD_STORE_FILE")
val uploadStorePassword = uploadSetting("storePassword", "STR_UPLOAD_STORE_PASSWORD")
val uploadKeyAlias = uploadSetting("keyAlias", "STR_UPLOAD_KEY_ALIAS")
val uploadKeyPassword = uploadSetting("keyPassword", "STR_UPLOAD_KEY_PASSWORD")
val hasUploadKey = listOf(uploadStoreFile, uploadStorePassword, uploadKeyAlias, uploadKeyPassword)
    .all { it != null }

android {
    namespace = "de.streborn.app"

    // The release build's "lint vital" pass also analyses the plugins, and
    // Android lint crashes inside webview_flutter_android's generated Kotlin
    // (NoSuchMethodError in JavaDocParser, a lint bug, first CI run
    // 2026-11-26). flutter analyze and the tests still run in CI.
    lint {
        checkReleaseBuilds = false
    }
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "de.streborn.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasUploadKey) {
            create("upload") {
                // A relative path in key.properties is relative to android/.
                storeFile = rootProject.file(uploadStoreFile!!)
                storePassword = uploadStorePassword
                keyAlias = uploadKeyAlias
                keyPassword = uploadKeyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasUploadKey) {
                signingConfigs.getByName("upload")
            } else {
                logger.lifecycle("No upload key configured: signing the release build with the debug key.")
                signingConfigs.getByName("debug")
            }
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
