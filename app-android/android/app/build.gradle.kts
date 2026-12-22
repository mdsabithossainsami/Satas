import java.io.File
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The public edition asks for neither Accessibility nor Notification access (see src/family)
val family = true

android {
    namespace = "com.satas.phone"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true // needed by the WireGuard library
    }

    defaultConfig {
        applicationId = "com.satas.phone"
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

    if (family) sourceSets.getByName("release").manifest.srcFile("src/family/AndroidManifest.xml")

    // yt-dlp runs Python from the native library folder, so the .so files must be unpacked on install.
    packaging {
        jniLibs {
            useLegacyPackaging = true
            // The download engine (Python + ffmpeg) is big native code; phones since about 2017 are arm64.
            excludes += listOf("lib/x86/**", "lib/x86_64/**", "lib/armeabi-v7a/**")
            // command-line tools of WireGuard for rooted phones; the VPN here runs on libwg-go.so alone
            excludes += listOf("**/libwg.so", "**/libwg-quick.so")
            // these are zip archives named .so, not real libraries: nothing to strip
            keepDebugSymbols += listOf("**/libpython.zip.so", "**/libffmpeg.zip.so")
        }
    }

    // The release key is never in this folder: SATAS_KEY_PROPERTIES names the file that points to it.
    val keyProps = Properties().apply {
        val f = System.getenv("SATAS_KEY_PROPERTIES")?.let { File(it) }
        if (f != null && f.exists()) f.inputStream().use { load(it) }
    }
    signingConfigs {
        create("release") {
            if (keyProps.getProperty("storeFile") != null) {
                storeFile = file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keyProps.getProperty("storeFile") != null) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
            // no debugging of the release app
            isDebuggable = false
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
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
    // swipeable Wi-Fi / mobile pages in the speed-meter popup
    implementation("androidx.viewpager2:viewpager2:1.1.0")
    // Satas Player (subtitles, sound tracks, speed)
    implementation("androidx.media3:media3-exoplayer:1.4.1")
    implementation("androidx.media3:media3-ui:1.4.1")
    implementation("androidx.media3:media3-session:1.4.1")
    implementation("androidx.recyclerview:recyclerview:1.3.2")
    // share files from the Storage page with other apps
    implementation("androidx.core:core-ktx:1.13.1")
    // Google's on-device document and QR scanners (through Play services, so they add almost nothing to the app)
    implementation("com.google.android.gms:play-services-mlkit-document-scanner:16.0.0")
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
    implementation("com.google.android.gms:play-services-mlkit-text-recognition:19.0.1")
    // VPN: the official WireGuard library
    implementation("com.wireguard.android:tunnel:1.0.20260102")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    // Downloader: Engine.kt starts yt-dlp with the programs in src/main/jniLibs; this unpacks them (it knows symbolic links)
    implementation("org.apache.commons:commons-compress:1.12")
}
