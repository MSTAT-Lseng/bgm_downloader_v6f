pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}

include(":app")

// Two approved plugins predate AGP 9 / built-in Kotlin. Keep their original pub-cache
// files untouched and configure patched project copies instead.
val pluginCompatRoot = file("plugin-compat")

fun preparePluginCompat(
    pluginProject: ProjectDescriptor,
    patchBuildScript: (String) -> String,
) {
    val targetDir = File(pluginCompatRoot, pluginProject.name)
    pluginProject.projectDir.copyRecursively(targetDir, overwrite = true)
    val buildFile = File(targetDir, "build.gradle")
    if (buildFile.isFile) {
        buildFile.writeText(patchBuildScript(buildFile.readText()))
    }
    pluginProject.projectDir = targetDir
}

preparePluginCompat(project(":flutter_inappwebview_android")) { script ->
    script.replace(
        "getDefaultProguardFile('proguard-android.txt')",
        "getDefaultProguardFile('proguard-android-optimize.txt')",
    )
}

preparePluginCompat(project(":flutter_js")) { script ->
    script
        .replace("apply plugin: 'kotlin-android'\n", "")
        .replace(
            "    kotlinOptions {\n        jvmTarget = JavaVersion.VERSION_1_8.toString()\n    }\n",
            "    compileOptions {\n        sourceCompatibility = JavaVersion.VERSION_17\n        targetCompatibility = JavaVersion.VERSION_17\n    }\n",
        )
        .replace(
            "android {\n",
            "kotlin {\n    compilerOptions {\n        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)\n    }\n}\n\nandroid {\n",
        )
}