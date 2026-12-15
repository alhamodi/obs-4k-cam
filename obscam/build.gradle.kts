plugins {
  alias(libs.plugins.android.application)
}

android {
  namespace = "com.obscam.srt4k"
  compileSdk = 35

  defaultConfig {
    applicationId = "com.obscam.srt4k"
    minSdk = 24
    targetSdk = 35
    versionCode = 400
    versionName = "4.0.0"
  }

  signingConfigs {
    create("release") {
      val ksPath = System.getenv("ANDROID_KEYSTORE_PATH")
      if (!ksPath.isNullOrBlank() && file(ksPath).exists()) {
        storeFile = file(ksPath)
        storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
        keyAlias = System.getenv("ANDROID_KEY_ALIAS")
        keyPassword = System.getenv("ANDROID_KEY_PASSWORD")
      }
    }
  }

  buildTypes {
    release {
      isMinifyEnabled = false
      proguardFiles(
        getDefaultProguardFile("proguard-android-optimize.txt"),
        "proguard-rules.pro"
      )
      val releaseSigning = signingConfigs.findByName("release")
      if (releaseSigning?.storeFile != null) {
        signingConfig = releaseSigning
      }
    }
  }

  androidResources {
    @Suppress("UnstableApiUsage")
    generateLocaleConfig = true
  }

  testOptions {
    unitTests.isReturnDefaultValues = true
  }

  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
}

kotlin {
  jvmToolchain(17)
}

dependencies {
  implementation(project(":library"))
  implementation(libs.androidx.appcompat)
  implementation(libs.androidx.constraintlayout)
  implementation(libs.kotlinx.coroutines.android)
  implementation("com.google.android.material:material:1.12.0")
  implementation("com.journeyapps:zxing-android-embedded:4.3.0")

  testImplementation(libs.junit)
  testImplementation("org.json:json:20240303")
}
