import java.io.File
import java.util.Base64
import java.util.Properties
import org.gradle.api.GradleException
import org.gradle.api.artifacts.component.ModuleComponentIdentifier
import org.gradle.api.artifacts.component.ProjectComponentIdentifier

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val dartDefines = if (project.hasProperty("dart-defines")) {
    project.property("dart-defines").toString()
        .split(",")
        .mapNotNull { encoded ->
            val trimmed = encoded.trim()
            if (trimmed.isEmpty()) {
                null
            } else {
                try {
                    String(Base64.getDecoder().decode(trimmed), Charsets.UTF_8)
                } catch (_: IllegalArgumentException) {
                    null
                }
            }
        }
        .associate { entry ->
            val idx = entry.indexOf('=')
            if (idx >= 0) entry.substring(0, idx) to entry.substring(idx + 1) else entry to ""
        }
} else {
    emptyMap()
}
val allowUnsignedRelease = (project.hasProperty("allowUnsignedRelease") &&
    project.property("allowUnsignedRelease").toString().toBoolean()) ||
    dartDefines["ALLOW_UNSIGNED_RELEASE"].equals("true", ignoreCase = true)
val isFossBuild = (project.hasProperty("foss") &&
    project.property("foss").toString().toBoolean()) ||
    dartDefines["FOSS_BUILD"].equals("true", ignoreCase = true)

var releaseKeystoreError: String? = null
var releaseStoreFile: File? = null
if (!keystorePropertiesFile.exists()) {
    releaseKeystoreError =
        "Missing android/key.properties. Release builds require a release signing keystore " +
        "(run scripts/generate_release_keystore.sh, configure CI signing secrets, or pass " +
        "--dart-define=ALLOW_UNSIGNED_RELEASE=true / -PallowUnsignedRelease=true for an " +
        "explicitly unsigned F-Droid build). " +
        "Refusing to fall back to debug signing."
} else {
    keystorePropertiesFile.bufferedReader(Charsets.UTF_8).use { keystoreProperties.load(it) }
    val requiredKeys = listOf("keyAlias", "keyPassword", "storeFile", "storePassword")
    val missingKeys = requiredKeys.filter { keystoreProperties.getProperty(it).isNullOrBlank() }
    if (missingKeys.isNotEmpty()) {
        releaseKeystoreError =
            "android/key.properties is missing required keys: ${missingKeys.joinToString(", ")}. " +
            "Refusing to fall back to debug signing."
    } else {
        val candidate = file(keystoreProperties.getProperty("storeFile"))
        if (!candidate.isFile) {
            releaseKeystoreError =
                "Release keystore file not found at ${candidate.path} " +
                "(referenced by android/key.properties). Refusing to fall back to debug signing."
        } else {
            releaseStoreFile = candidate
        }
    }
}
val hasReleaseKeystore = releaseKeystoreError == null && releaseStoreFile != null

android {
    namespace = "com.portfoliopulse.portfolio_pulse"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    sourceSets {
        if (isFossBuild) {
            // Merge overlay manifest on release builds to remove REQUEST_INSTALL_PACKAGES for F-Droid
            getByName("release") {
                manifest.srcFile("src/foss/AndroidManifest.xml")
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.portfoliopulse.portfolio_pulse"
        minSdk = maxOf(flutter.minSdkVersion, 23)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    lint {
        fatal.add("NewApi")
        abortOnError = true
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = releaseStoreFile
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            if (hasReleaseKeystore) {
                signingConfig = signingConfigs.getByName("release")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            val rules = mutableListOf<Any>(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            if (!isFossBuild) {
                rules.add("proguard-google.pro")
            }
            proguardFiles(*rules.toTypedArray())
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
    // Apache-2.0 licensed open-source PDF text extractor (replaces proprietary Syncfusion PDF)
    implementation("com.tom-roush:pdfbox-android:2.0.27.0")
    // Apache-2.0 AndroidX WorkManager for periodic background price alerts & DCA reminders
    implementation("androidx.work:work-runtime-ktx:2.9.1")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20180813")
}

val verifyFossDependencies = tasks.register("verifyFossDependencies") {
    group = "verification"
    description = "Fails the build if a FOSS build (-Pfoss=true) includes Google Sign-In or Play Services."
    doLast {
        val forbiddenPlugins = rootProject.subprojects
            .map { it.name }
            .filter { name ->
                name.contains("google_sign_in", ignoreCase = true) ||
                    name.contains("firebase", ignoreCase = true) ||
                    name.contains("play_services", ignoreCase = true)
            }
        if (forbiddenPlugins.isNotEmpty()) {
            throw GradleException(
                "FOSS build (-Pfoss=true) detected forbidden Flutter plugin subproject(s): " +
                    "${forbiddenPlugins.joinToString(", ")}. " +
                    "Copy pubspec_overrides.foss.yaml to pubspec_overrides.yaml and run 'flutter pub get' first."
            )
        }

        val forbiddenGroups = listOf(
            "com.google.android.gms",
            "com.google.firebase",
            "com.google.android.play",
            "com.google.android.datatransport",
            "com.google.android.libraries.identity.googleid"
        )
        val configurationsToCheck = listOf("releaseCompileClasspath", "releaseRuntimeClasspath")
        val checkedConfigs = mutableSetOf<String>()
        val offending = mutableSetOf<String>()
        for (configName in configurationsToCheck) {
            val cfg = configurations.findByName(configName) ?: continue
            checkedConfigs.add(configName)
            for (component in cfg.incoming.resolutionResult.allComponents) {
                when (val id = component.id) {
                    is ModuleComponentIdentifier -> {
                        if (forbiddenGroups.any { id.group == it || id.group.startsWith("$it.") } ||
                            id.module.contains("google_sign_in", ignoreCase = true) ||
                            id.module.contains("play-services", ignoreCase = true) ||
                            id.module.contains("play_services", ignoreCase = true) ||
                            id.module.contains("firebase", ignoreCase = true)
                        ) {
                            offending.add("$configName -> ${id.group}:${id.module}:${id.version}")
                        }
                    }
                    is ProjectComponentIdentifier -> {
                        if (id.projectPath.contains("google_sign_in", ignoreCase = true) ||
                            id.projectPath.contains("firebase", ignoreCase = true) ||
                            id.projectPath.contains("play_services", ignoreCase = true)
                        ) {
                            offending.add("$configName -> project ${id.projectPath}")
                        }
                    }
                }
            }
        }
        if (checkedConfigs.size != configurationsToCheck.size) {
            val missing = configurationsToCheck.filterNot { it in checkedConfigs }
            throw GradleException(
                "verifyFossDependencies could not inspect required Gradle configuration(s): " +
                    missing.joinToString(", ")
            )
        }
        if (offending.isNotEmpty()) {
            throw GradleException(
                "FOSS build (-Pfoss=true) detected proprietary Google/Play Services dependencies:\n" +
                    offending.sorted().joinToString("\n") +
                    "\nCopy pubspec_overrides.foss.yaml to pubspec_overrides.yaml and run 'flutter pub get' first."
            )
        }
    }
}

gradle.taskGraph.whenReady {
    val runningReleaseBuild = allTasks.any { task ->
        task.project.path == project.path &&
            task.name.contains("Release") &&
            (task.name.startsWith("assemble") ||
                task.name.startsWith("bundle") ||
                task.name.startsWith("package") ||
                task.name.startsWith("sign") ||
                task.name.startsWith("validateSigning"))
    }
    if (runningReleaseBuild && !hasReleaseKeystore && !allowUnsignedRelease) {
        throw GradleException(releaseKeystoreError!!)
    }
    if (isFossBuild) {
        val forbiddenPlugins = rootProject.subprojects
            .map { it.name }
            .filter { name ->
                name.contains("google_sign_in", ignoreCase = true) ||
                    name.contains("firebase", ignoreCase = true) ||
                    name.contains("play_services", ignoreCase = true)
            }
        if (forbiddenPlugins.isNotEmpty()) {
            throw GradleException(
                "FOSS build (-Pfoss=true) detected forbidden Flutter plugin subproject(s): " +
                    "${forbiddenPlugins.joinToString(", ")}. " +
                    "Copy pubspec_overrides.foss.yaml to pubspec_overrides.yaml and run 'flutter pub get' first."
            )
        }
    }
}

if (isFossBuild) {
    tasks.matching { task ->
        task.name == "preReleaseBuild" ||
            task.name == "assembleRelease" ||
            task.name == "bundleRelease"
    }.configureEach {
        dependsOn(verifyFossDependencies)
    }
}
