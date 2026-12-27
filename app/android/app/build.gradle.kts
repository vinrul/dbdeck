import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProps = Properties()
val keystorePropCandidates = listOf(
    rootProject.file("../../packaging/android/keystore.properties"),
    rootProject.file("keystore.properties"),
    rootProject.file("key.properties"),
)
val loadedKeystorePropsFile = keystorePropCandidates.firstOrNull { it.exists() }
if (loadedKeystorePropsFile != null) {
    FileInputStream(loadedKeystorePropsFile).use { keystoreProps.load(it) }
}

fun resolveSigningValue(envKey: String, propKey: String): String? {
    val fromEnv = System.getenv(envKey)?.trim()
    if (!fromEnv.isNullOrEmpty()) return fromEnv
    val fromProp = keystoreProps.getProperty(propKey)?.trim()
    return if (fromProp.isNullOrEmpty()) null else fromProp
}

val releaseStoreFilePath = resolveSigningValue("DBDECK_ANDROID_KEYSTORE_PATH", "storeFile")
val releaseStorePassword = resolveSigningValue("DBDECK_ANDROID_KEYSTORE_PASSWORD", "storePassword")
val releaseKeyAlias = resolveSigningValue("DBDECK_ANDROID_KEY_ALIAS", "keyAlias")
val releaseKeyPassword = resolveSigningValue("DBDECK_ANDROID_KEY_PASSWORD", "keyPassword")
val hasReleaseSigning =
    releaseStoreFilePath != null &&
        releaseStorePassword != null &&
        releaseKeyAlias != null &&
        releaseKeyPassword != null

android {
    namespace = "com.dbdeck.dbdeck"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = System.getenv("DBDECK_ANDROID_NDK_VERSION")?.takeIf { it.isNotBlank() }
        ?: flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.dbdeck.dbdeck"
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                val resolvedStore = file(releaseStoreFilePath!!)
                storeFile = if (resolvedStore.isAbsolute || loadedKeystorePropsFile == null) {
                    resolvedStore
                } else {
                    loadedKeystorePropsFile.parentFile.resolve(releaseStoreFilePath)
                }
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                println("WARNING: DBDeck Android release signing not configured (packaging/android/keystore.properties). Falling back to debug keystore.")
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
