plugins {
    id("com.android.application")
}

android {
    buildFeatures { buildConfig = true }
    namespace = "dev.zynko.camera"
    compileSdk = 36
    buildToolsVersion = "36.0.0"

    defaultConfig {
        // A new id, so it installs beside the old Zynko camera app.
        applicationId = "dev.zynko.camera"
        minSdk = 28
        targetSdk = 36
        versionCode = 1
        versionName = "0.3.0"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            // Debug-signed until there is a release key.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

dependencies {
    val streampack = "3.2.0"
    implementation("io.github.thibaultbee.streampack:streampack-core:$streampack")
    implementation("io.github.thibaultbee.streampack:streampack-ui:$streampack")
    implementation("io.github.thibaultbee.streampack:streampack-srt:$streampack")
    implementation("androidx.appcompat:appcompat:1.7.1")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.9.4")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250517")
}
