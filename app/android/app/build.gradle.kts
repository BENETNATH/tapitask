import java.util.Properties

plugins {
    id("com.android.application")
    // AGP 9 ships built-in Kotlin support ("kotlin-android" no longer needed).
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.tapitask.tapitask"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }


    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.tapitask.tapitask"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // CI restores the existing release identity under android/app.
    // Older local setup scripts wrote android/key.properties instead.
    // A CI release must never silently use the debug key.
    val requireReleaseSigning = System.getenv("TAPITASK_REQUIRE_RELEASE_SIGNING") == "true"
    val ciProperties = rootProject.file("app/key.properties")
    val localProperties = rootProject.file("key.properties")
    val keystorePropertiesFile = if (requireReleaseSigning || ciProperties.isFile) {
        ciProperties
    } else {
        localProperties
    }
    val keystoreProperties = Properties()
    if (requireReleaseSigning) {
        require(ciProperties.isFile && file("tapitask-release.jks").isFile) {
            "CI release signing is required: missing restored keystore or key.properties"
        }
    }
    if (keystorePropertiesFile.isFile) {
        keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
        require(listOf("storePassword", "keyAlias", "keyPassword").all {
            !keystoreProperties.getProperty(it).isNullOrEmpty()
        }) { "Incomplete Android signing properties" }
    }

    signingConfigs {
        if (keystorePropertiesFile.isFile) {
            create("release") {
                // Ignore machine-specific storeFile paths on CI.
                storeFile = if (requireReleaseSigning) {
                    file("tapitask-release.jks")
                } else {
                    file(requireNotNull(keystoreProperties.getProperty("storeFile")))
                }
                storePassword = keystoreProperties["storePassword"] as String
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.isFile) {
                signingConfigs.getByName("release")
            } else {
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


dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation("com.google.android.gms:play-services-auth:21.5.1")
}
