plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.sweetstudio.sweet_studio_personal"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.sweetstudio.sweet_studio_personal"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Build for ARM64 only — covers all modern Android phones
        ndk {
            abiFilters.add("arm64-v8a")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            ndk {
                abiFilters += "arm64-v8a"
            }
        }
        debug {
            isMinifyEnabled = false
            ndk {
                abiFilters += "arm64-v8a"
            }
        }
    }

    // Disable lint to avoid FileSystemException on large APKs
    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }

    // Exclude non-ARM ABIs and large debug-only libraries
    packaging {
        resources.excludes.addAll(listOf(
            "META-INF/DEPENDENCIES",
            "META-INF/LICENSE",
            "META-INF/LICENSE.txt",
            "META-INF/NOTICE",
            "META-INF/NOTICE.txt",
            "META-INF/*.kotlin_module",
            "META-INF/multi-release/*",
            "kotlin/*",
            "debug/*",
            "release/*",
            "profile/*",
            "com/android/tools/external/lib/*",
            "lib/*/libclang*.so",
            "lib/*/libLLVM*.so"
        ))
        jniLibs.excludes.addAll(listOf(
            "lib/x86_64/**",
            "lib/armeabi-v7a/**",
            "lib/armeabi/**"
        ))
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
