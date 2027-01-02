plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "net.vipe.aionex"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Same id as the current Play listing, so the store update replaces the old shell app.
        applicationId = "net.vipe.aionex"
        // Android 8.1+, the same floor as the retired WebView wrapper.
        minSdk = 27
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // N-11: the store key never enters git. The build server passes it through the
    // environment (the same release key as vip-e.net/.well-known/assetlinks.json);
    // without it (CI, laptops) release builds stay debug-signed and only for testing.
    val storeFilePath = System.getenv("AIONEX_ANDROID_KEYSTORE")
    val releaseKey = storeFilePath?.let { file(it) }?.takeIf { it.isFile }
    signingConfigs {
        if (releaseKey != null) {
            create("release") {
                storeFile = releaseKey
                storePassword = System.getenv("AIONEX_ANDROID_STORE_PASSWORD")
                keyAlias = System.getenv("AIONEX_ANDROID_KEY_ALIAS") ?: "aionex"
                keyPassword = System.getenv("AIONEX_ANDROID_KEY_PASSWORD")
                    ?: System.getenv("AIONEX_ANDROID_STORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            // R8: shrink and obfuscate the Java/Kotlin side (Dart is obfuscated by
            // `flutter build --obfuscate`).
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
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
