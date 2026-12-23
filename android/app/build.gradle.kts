
import java.util.Properties

plugins {
    id("com.android.application")

    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

val configuredStoreFilePath =
    keystoreProperties.getProperty("storeFile")?.trim().orEmpty()
val configuredKeyAlias =
    keystoreProperties.getProperty("keyAlias")?.trim().orEmpty()
val configuredStorePassword =
    keystoreProperties.getProperty("storePassword")?.trim().orEmpty()
val configuredKeyPassword =
    keystoreProperties.getProperty("keyPassword")?.trim().orEmpty()
val resolvedStoreFile =
    if (configuredStoreFilePath.isNotEmpty()) {
        val appRelative = file(configuredStoreFilePath)
        if (appRelative.exists()) appRelative else rootProject.file(configuredStoreFilePath)
    } else {
        null
    }
val hasReleaseKeystore =
    keystorePropertiesFile.exists() &&
        configuredKeyAlias.isNotEmpty() &&
        configuredStorePassword.isNotEmpty() &&
        configuredKeyPassword.isNotEmpty() &&
        resolvedStoreFile != null &&
        resolvedStoreFile.exists()

android {
    namespace = "com.solankisoftware.aquasort"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.solankisoftware.aquasort"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion

        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = configuredKeyAlias
                keyPassword = configuredKeyPassword
                storeFile = resolvedStoreFile
                storePassword = configuredStorePassword
            }
        }
    }

    buildTypes {
        release {
            if (hasReleaseKeystore) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

gradle.taskGraph.whenReady {
    val runningReleasePackaging = allTasks.any { task ->
        task.project == project &&
            task.name.contains("Release") &&
            (task.name.startsWith("assemble") ||
                task.name.startsWith("bundle") ||
                task.name.startsWith("package") ||
                task.name.startsWith("sign") ||
                task.name.startsWith("validateSigning"))
    }
    if (runningReleasePackaging && !hasReleaseKeystore) {
        throw GradleException(
            "Release signing is not configured. Create android/key.properties " +
                "with valid storeFile, storePassword, keyAlias, and keyPassword entries " +
                "before building a release APK or AAB."
        )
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
