plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.prestonmotor.preston_guest_scout"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    val hasPrestonKeystore = file("preston-signing.keystore").exists()

    signingConfigs {
        if (hasPrestonKeystore) {
            create("preston") {
                storeFile = file("preston-signing.keystore")
                storePassword = "android"
                keyAlias = "androiddebugkey"
                keyPassword = "android"
            }
        }
    }

    defaultConfig {
        applicationId = "com.prestonmotor.preston_guest_scout"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        debug {
            signingConfig = if (hasPrestonKeystore) {
                signingConfigs.getByName("preston")
            } else {
                signingConfigs.getByName("debug")
            }
        }
        release {
            signingConfig = if (hasPrestonKeystore) {
                signingConfigs.getByName("preston")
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

dependencies {
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("com.google.android.gms:play-services-auth:21.2.0")
}

flutter {
    source = "../.."
}

val repoRootDir: File = rootDir.parentFile.parentFile

tasks.matching { it.name == "assembleRelease" || it.name == "assembleDebug" }.configureEach {
    val isDebugTask = name == "assembleDebug"
    doLast {
        val builtName = if (isDebugTask) "app-debug.apk" else "app-release.apk"
        val builtApk = File(repoRootDir, "flutter_app/build/app/outputs/flutter-apk/$builtName")
        val targetApk = File(repoRootDir, "releases/preston-guest-scout.apk")
        val uploaderScript = File(repoRootDir, "scripts/upload-apk-to-drive.mjs")
        if (builtApk.exists()) {
            targetApk.parentFile.mkdirs()
            builtApk.copyTo(targetApk, overwrite = true)
            if (!isDebugTask && uploaderScript.exists()) {
                try {
                    val proc = ProcessBuilder("node", uploaderScript.absolutePath, "--force")
                        .directory(repoRootDir)
                        .redirectErrorStream(true)
                        .start()
                    val out = proc.inputStream.bufferedReader().readText()
                    proc.waitFor()
                    println(out)
                } catch (e: Exception) {
                    println("[APK Drive Sync] Skipped automatic upload: ${e.message}")
                }
            }
        }
    }
}

