plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.videocompressor.app"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        applicationId = "dev.videocompressor.app"
        // Android 7.0+; required for the bundled FFmpeg executables and
        // modern MediaStore/FileProvider APIs.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Bundled FFmpeg binaries cover emulator x86_64 and modern phones.
        // ABI splits set their own filters; abiFilters conflicts with them.
        if (project.findProperty("split-per-abi")?.toString()?.toBoolean() != true) {
            ndk {
                abiFilters += listOf("arm64-v8a", "x86_64")
            }
        }
    }

    splits {
        abi {
            if (project.findProperty("split-per-abi")?.toString()?.toBoolean() == true) {
                // Only arm64-v8a (phones) and x86_64 (emulators) are supported.
                exclude("armeabi-v7a", "x86")
            }
        }
    }

    packaging {
        jniLibs {
            // Extract the bundled executables (libvcffmpeg.so /
            // libvcffprobe.so) and youtubedl-android payloads into
            // nativeLibraryDir so Android allows executing them on API 29+.
            useLegacyPackaging = true
            // Only arm64-v8a (phones) and x86_64 (emulators) are supported.
            excludes += listOf("lib/armeabi-v7a/**", "lib/x86/**")
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

dependencies {
    implementation("androidx.core:core:1.13.1")
    // In-process yt-dlp (bundled Python + QuickJS + FFmpeg) for YouTube/Shorts.
    implementation("io.github.junkfood02.youtubedl-android:library:0.18.1")
    implementation("io.github.junkfood02.youtubedl-android:ffmpeg:0.18.1")
}

flutter {
    source = "../.."
}
