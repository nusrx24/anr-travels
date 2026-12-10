plugins {
    id("com.android.application")
    // No google-services plugin: it auto-created a Firebase app for the
    // PRODUCTION project before Dart started, which broke the local demo
    // ("duplicate-app") and could attach a test build to production. The
    // app passes its Firebase settings explicitly from Dart (main.dart).
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Production staff app (scripts/build-production.ps1 sets ANR_PRODUCTION
// and the release key, typed hidden, never stored here): ANR's own app ID,
// signed with ANR's key. Demo and test builds keep the old ID and the
// debug key, so they can never replace the real app on a phone.
val anrProduction = System.getenv("ANR_PRODUCTION") == "true"

android {
    namespace = "com.example.anr_travels"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = if (anrProduction) "lk.anrtravels.staff"
            else "com.example.anr_travels"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (anrProduction) {
            create("anr") {
                val env = { name: String -> System.getenv(name)
                    ?: throw GradleException("$name is not set: use " +
                        "scripts/build-production.ps1") }
                storeFile = file(env("ANR_KEYSTORE"))
                storePassword = env("ANR_KEYSTORE_PASSWORD")
                keyAlias = env("ANR_KEY_ALIAS")
                keyPassword = env("ANR_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            // Production: ANR's key (never the debug key). Demo/test release
            // builds keep the debug key.
            signingConfig = signingConfigs.getByName(
                if (anrProduction) "anr" else "debug")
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
