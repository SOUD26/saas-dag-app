plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.saasdag.saas_dag_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.saasdag.saas_dag_app"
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

    // Llave de firma propia: el CI la arma desde secretos de GitHub (ANDROID_KEYSTORE_*). La llave NO vive en el repo.
    // Sin esas variables (compilación local) se firma con la llave de depuración, que no sirve para publicar.
    val keystorePath: String? = System.getenv("ANDROID_KEYSTORE_PATH")
    if (!keystorePath.isNullOrEmpty()) {
        signingConfigs {
            create("release") {
                storeFile = file(keystorePath)
                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (!keystorePath.isNullOrEmpty()) signingConfigs.getByName("release")
                            else signingConfigs.getByName("debug")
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

// La alarma nativa (PanicMessagingService) hereda del servicio de Firebase del plugin. Solo para compilar:
// en ejecución la librería la trae el plugin firebase_messaging (así no hay dos versiones).
dependencies {
    compileOnly("com.google.firebase:firebase-messaging:24.1.0")
    // Pruebas de las reglas que no dependen de Android (NoDutyRule, PanicLaneRule).
    testImplementation("junit:junit:4.13.2")
    // Android simulado, para probar qué revive un pánico pendiente (PanicLaneReviveTest). Solo en pruebas.
    testImplementation("org.robolectric:robolectric:4.14.1")
}

// El registro nombra cada prueba de Kotlin: un "BUILD SUCCESSFUL" solo no dice cuáles corrieron.
tasks.withType<Test>().configureEach {
    testLogging { events("passed", "failed", "skipped") }
    // En el CI, el Android simulado ya está en esta carpeta (ci/android-simulado.sh) y Robolectric no sale a la red: si
    // falta el archivo, las pruebas fallan. Sin la variable (en una computadora) lo baja solo, como siempre.
    val robolectricDir: String? = System.getenv("ROBOLECTRIC_DIR")
    if (!robolectricDir.isNullOrEmpty()) {
        systemProperty("robolectric.offline", "true")
        systemProperty("robolectric.dependency.dir", robolectricDir)
    }
}

// Baja y compila todo lo que usan las pruebas de Kotlin, sin correrlas. Después se corren con --offline.
// Depende de los archivos que usa la tarea de pruebas, no de la tarea: con `named(...).map { }` Gradle también la corría.
tasks.register("prepararPruebasKotlin") {
    val librerias = tasks.named<Test>("testDebugUnitTest").get().classpath
    dependsOn(librerias)
    doLast { librerias.files }
}
