plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.petalnet.loom_ui_shell"
    // flutter_local_notifications 23 and androidx.core 1.19 need API 37.
    compileSdk = 37
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications needs java.time on older Android.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.petalnet.loom_ui_shell"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["label"] = "Loom"
        // Where the browser comes back to (#255): see browser_trip.dart.
        manifestPlaceholders["signInScheme"] = "io.github.petalnet.loom"
        // tool/build_apk.dart --test-app: installs beside the real Loom, with
        // its own data, since only main's builds have the release signature.
        if (providers.gradleProperty("loomTestApp").isPresent) {
            applicationIdSuffix = ".test"
            manifestPlaceholders["label"] = "Loom Test"
            manifestPlaceholders["signInScheme"] = "io.github.petalnet.loom.test"
        }
    }

    // A list for Google Play, encrypted differently by every build.
    dependenciesInfo.includeInApk = false

    packaging {
        // Voice transcripts use sherpa-onnx's C library; nothing uses this one.
        jniLibs.excludes += "**/libsherpa-onnx-cxx-api.so"
    }

    buildTypes {
        release {
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "openbubbles.pro", "crash-reports.pro")
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            // It differs between a clone and a worktree. GIT_SHA has the commit.
            vcsInfo.include = false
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

dependencies {
    implementation("net.java.dev.jna:jna:5.12.0@aar")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
