import java.time.ZoneOffset
import java.time.ZonedDateTime

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

val nowUtc = ZonedDateTime.now(ZoneOffset.UTC)
val datePrefix = (nowUtc.year % 100) * 10000 + nowUtc.monthValue * 100 + nowUtc.dayOfMonth
val buildCounter = (System.getenv("BUILD_NUMBER")?.toIntOrNull() ?: 1).coerceIn(1, 999)
val computedVersionCode = datePrefix * 1000 + buildCounter

android {
    namespace = "io.github.djuuan.linkmydroid"
    compileSdk = 35

    defaultConfig {
        applicationId = "io.github.djuuan.linkmydroid"
        minSdk = 30
        targetSdk = 35
        versionCode = computedVersionCode
        versionName = "1.1.0"

        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            // Release APK is signed externally by app/build.sh using app/keys/linkmydroid-release.jks
            signingConfig = signingConfigs.getByName("debug")
        }
        debug {
            applicationIdSuffix = ".dev"
            versionNameSuffix = "-dev"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    packaging {
        resources {
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
        }
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2025.05.00")
    implementation(composeBom)

    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.7")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    implementation("androidx.navigation:navigation-compose:2.8.9")

    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")

    // Coroutines & Networking (OkHttp WebSocket for optional Relay)
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")

    // Encrypted storage for pairing key & relay credentials
    implementation("androidx.security:security-crypto:1.1.0-alpha06")

    // CameraX + pure open-source ZXing QR decoder (zero Google ML Kit telemetry)
    val cameraxVersion = "1.4.2"
    implementation("androidx.camera:camera-core:$cameraxVersion")
    implementation("androidx.camera:camera-camera2:$cameraxVersion")
    implementation("androidx.camera:camera-lifecycle:$cameraxVersion")
    implementation("androidx.camera:camera-view:$cameraxVersion")
    implementation("com.google.zxing:core:3.5.3")

    // BouncyCastle for pure-JVM wireless ADB TLS certificate generation & SPAKE2/X509
    implementation("org.bouncycastle:bcpkix-jdk18on:1.79")
    implementation("org.bouncycastle:bcprov-jdk18on:1.79")

    // Unit tests (verify canonical protocol/vectors.json)
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}
