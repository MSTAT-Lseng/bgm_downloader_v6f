import java.io.File
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseSigningPropertiesFile = rootProject.file("../key.properties")
val releaseSigningProperties = Properties().apply {
    if (releaseSigningPropertiesFile.isFile) {
        releaseSigningPropertiesFile.inputStream().use { load(it) }
    }
}

fun releaseSigningProperty(name: String): String =
    releaseSigningProperties.getProperty(name)?.takeIf { it.isNotBlank() }
        ?: throw GradleException("Missing '$name' in ${releaseSigningPropertiesFile.path}")

val configuredReleaseStoreFile = releaseSigningProperties.getProperty("storeFile")
val releaseStoreFile = configuredReleaseStoreFile
    ?.takeIf { it.isNotBlank() }
    ?.let { File(it).let { file -> if (file.isAbsolute) file else rootProject.file("../$it") } }
val releaseSigningConfigured =
    releaseSigningPropertiesFile.isFile &&
        releaseStoreFile?.isFile == true &&
        listOf("storeFile", "storePassword", "keyAlias", "keyPassword").all {
            !releaseSigningProperties.getProperty(it).isNullOrBlank()
        }

android {
    namespace = "m20.bgm.downloader.v5"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "m20.bgm.downloader.v5"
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
        if (releaseSigningConfigured) {
            create("release") {
                keyAlias = releaseSigningProperty("keyAlias")
                keyPassword = releaseSigningProperty("keyPassword")
                storeFile = releaseStoreFile
                storePassword = releaseSigningProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            if (releaseSigningConfigured) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }

}

gradle.taskGraph.whenReady {
    if (!releaseSigningConfigured && allTasks.any { it.name.contains("Release") }) {
        throw GradleException(
            "Release signing is not configured. Restore key.properties and the release keystore " +
                "at the project root before building a release.",
        )
    }
}

// Flutter only passes split-per-abi from `flutter build apk --release --split-per-abi`.
// Enable it for every release invocation, including the plain `flutter build apk --release`.
val explicitSplitPerAbi = providers.gradleProperty("split-per-abi").orNull?.toBoolean() == true
val buildingReleaseApk = gradle.startParameter.taskNames.any {
    it.substringAfterLast(':').equals("assembleRelease", ignoreCase = true)
}
val splitReleaseApks = buildingReleaseApk || explicitSplitPerAbi

if (buildingReleaseApk && !explicitSplitPerAbi) {
    // Flutter's Gradle plugin adds ndk.abiFilters unless -Psplit-per-abi is passed.
    // AGP rejects those filters when ABI splits are enabled, so move filtering to splits.
    android.defaultConfig.ndk.abiFilters.clear()
    android.splits.abi {
        isEnable = true
        reset()
        include("armeabi-v7a", "arm64-v8a", "x86_64")
        isUniversalApk = false
    }
}

if (splitReleaseApks) {
    // The Flutter CLI's plain `build apk --release` path still looks for app-release.apk.
    // Provide an arm64-v8a convenience alias after the real split APKs are copied.
    val aliasTask = tasks.register("prepareReleaseApkAlias") {
        doLast {
            val outputDir = layout.buildDirectory.dir("outputs/flutter-apk").get().asFile
            val supportedAbiNames = setOf("armeabi-v7a", "arm64-v8a", "x86_64")
            val abiPattern = Regex("""app-(.+)-release\.apk""")
            outputDir.listFiles()
                ?.filter { it.isFile && abiPattern.matches(it.name) }
                ?.filter {
                    abiPattern.matchEntire(it.name)?.groupValues?.get(1) !in supportedAbiNames
                }
                ?.forEach { it.delete() }
            val arm64Apk = outputDir.resolve("app-arm64-v8a-release.apk")
            val aliasApk = outputDir.resolve("app-release.apk")
            if (arm64Apk.isFile) {
                arm64Apk.copyTo(aliasApk, overwrite = true)
            } else {
                aliasApk.delete()
            }
            outputDir.resolve("app-release.apk.sha1").delete()
        }
    }
    tasks.matching { it.name == "copyFlutterApksRelease" }.configureEach {
        finalizedBy(aliasTask)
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
