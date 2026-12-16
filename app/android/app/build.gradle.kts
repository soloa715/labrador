plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "io.github.soloa715.labrador"
    // flutter_local_notifications and androidx.core 1.19 compile against
    // API 37. Only the compile SDK; targetSdk stays Flutter's.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // flutter_local_notifications needs java.time on old Androids.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "io.github.soloa715.labrador"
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

    // Releases are signed with the project's key so each version installs
    // over the last. The release workflow writes it from repository
    // secrets; without them (forks, local builds) the debug key is used.
    val keystore = System.getenv("LABRADOR_KEYSTORE")
    signingConfigs {
        if (keystore != null && file(keystore).exists()) {
            create("labrador") {
                storeFile = file(keystore)
                storePassword = System.getenv("LABRADOR_KEYSTORE_PASSWORD")
                // Unset secrets arrive as empty strings.
                keyAlias = System.getenv("LABRADOR_KEY_ALIAS")?.ifEmpty { null } ?: "labrador"
                keyPassword = System.getenv("LABRADOR_KEY_PASSWORD")?.ifEmpty { null }
                    ?: System.getenv("LABRADOR_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("labrador")
                ?: signingConfigs.getByName("debug")
        }
    }
}

// The UnifiedPush connector brings tink-android and flutter_secure_storage
// brings tink (the JVM build): the same classes twice. Use tink-android
// for both, as the UnifiedPush docs advise.
configurations.all {
    val tink = "com.google.crypto.tink:tink-android:1.24.0"
    resolutionStrategy {
        force(tink)
        dependencySubstitution {
            substitute(module("com.google.crypto.tink:tink")).using(module(tink))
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
    // FileProvider, so the updater can hand a downloaded APK to the installer.
    implementation("androidx.core:core-ktx:1.15.0")
    // AppCompat launch theme for the biometric prompt (app lock) on Android 8 and older.
    implementation("androidx.appcompat:appcompat:1.7.0")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
