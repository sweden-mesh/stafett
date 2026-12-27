import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The release key: android/key.properties (never committed) names the keystore and its passwords.
// Without it a release build is signed with the debug key, as before.
val keyProperties = Properties()
val keyPropertiesFile = rootProject.file("key.properties")
if (keyPropertiesFile.exists()) {
    FileInputStream(keyPropertiesFile).use { keyProperties.load(it) }
}

// The sideloaded build, the one `flutter build apk` makes, updates itself from GitHub's releases and
// asks for INTERNET and REQUEST_INSTALL_PACKAGES. A Play build leaves both out: make it with
// `flutter build appbundle -Pstafett.play=true` (or ORG_GRADLE_PROJECT_stafett.play=true), and its
// release build takes src/play/AndroidManifest.xml, which removes them.
val playBuild = providers.gradleProperty("stafett.play").orNull == "true"

// The GPS bridge (lib/bridge/main.dart): a test app of our own with its own id, beside Stafett.
val bridgeBuild = providers.gradleProperty("stafett.bridge").orNull == "true"

android {
    namespace = "se.telamon.stafett"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = if (bridgeBuild) "se.telamon.stafett.bridge" else "se.telamon.stafett"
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
        if (keyPropertiesFile.exists()) {
            create("release") {
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
                storeFile = file(keyProperties.getProperty("storeFile"))
                storePassword = keyProperties.getProperty("storePassword")
            }
        }
    }

    if (playBuild) {
        sourceSets.getByName("release").manifest.srcFile("src/play/AndroidManifest.xml")
    }
    if (bridgeBuild) {
        sourceSets.getByName("release").manifest.srcFile("src/bridge/AndroidManifest.xml")
        sourceSets.getByName("main").kotlin.directories.add("src/bridge/kotlin")
    }
    // The Play build's own StoreUpdate.kt asks Google Play; the sideloaded build's does nothing.
    sourceSets.getByName("main").kotlin.directories.add(if (playBuild) "src/play/kotlin" else "src/sideload/kotlin")

    buildTypes {
        release {
            signingConfig = if (keyPropertiesFile.exists()) signingConfigs.getByName("release")
                            else signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // Google Play's update inside the app: in the Play build only.
    if (playBuild) implementation("com.google.android.play:app-update:2.1.0")
}

flutter {
    source = "../.."
}
