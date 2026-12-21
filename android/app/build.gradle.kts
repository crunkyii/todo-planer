import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Eigene Release-Signatur aus android/key.properties (steht in .gitignore).
// Ohne gleichbleibende Signatur lassen sich Updates nicht über die alte APK installieren.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKey = keystorePropertiesFile.exists()
val buildsRelease = gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }
if (hasReleaseKey) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
    // Unvollständige Datei: klar sagen, welcher Eintrag fehlt (nur der Name, nie ein Wert).
    // Ohne storeFile scheitert sonst jeder Build mit einer Meldung ohne Bezug zu key.properties,
    // ohne die übrigen erst der Signier-Schritt des Releases.
    val missing = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
        .filter { keystoreProperties.getProperty(it).isNullOrBlank() }
    if ("storeFile" in missing || (buildsRelease && missing.isNotEmpty())) {
        throw GradleException(
            "android/key.properties: es fehlt ${missing.joinToString(", ")}. Siehe docs/bauen.md.",
        )
    }
    if (buildsRelease && !file(keystoreProperties.getProperty("storeFile")).exists()) {
        throw GradleException("android/key.properties: die Datei aus storeFile gibt es nicht. Siehe docs/bauen.md.")
    }
} else if (buildsRelease) {
    throw GradleException(
        "android/key.properties fehlt – Release-APK kann nicht signiert werden. Siehe docs/bauen.md.",
    )
}

android {
    namespace = "at.todoliste.todo_liste"
    // flutter_local_notifications braucht mindestens SDK 37 zum Kompilieren.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Für geplante Erinnerungen (java.time auf älteren Android-Versionen)
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Eindeutige App-ID – nach der ersten Installation nicht mehr ändern,
        // sonst gilt die App auf dem Handy als neue App.
        applicationId = "at.todoliste.todo_liste"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Versionsnummer und -name kommen aus pubspec.yaml (`version: 1.0.0+1`).
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    lint {
        // Meldet nur android/local.properties (Doppelpunkt und \ in Windows-Pfaden). Die Datei erzeugt Flutter
        // bei jedem Build neu und sie ist nicht im Repo – dort lässt sich nichts dauerhaft ausbessern.
        disable += "PropertyEscape"
    }

    buildTypes {
        debug {
            // Eigene App-ID („Todo-Liste Test“): Die Debug-Version lässt sich neben der echten
            // App installieren und hat eigene Daten – zum gefahrlosen Ausprobieren.
            applicationIdSuffix = ".debug"
        }
        release {
            if (hasReleaseKey) {
                signingConfig = signingConfigs.getByName("release")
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

// Sicherheitsnetz für `flutter run`/`flutter test integration_test` (Debug): flutter liest App-ID und
// Start-Activity aus der gebauten APK (aapt). Scheitert das (APK gerade gesperrt oder halb geschrieben),
// nimmt flutter den LETZTEN `namespace = "…"`-Treffer dieser Datei als App-ID. Ohne die Zeile unten wäre
// das die ID der echten App – flutter würde sie stoppen, starten oder sogar deinstallieren.
// Mit ihr trifft der Rückfall die Test-Kopie (oder schlägt fehl). Muss die letzte Zeile mit „namespace“
// bleiben; geprüft in test/android_launch_id_test.dart.
// namespace = "at.todoliste.todo_liste.debug"
