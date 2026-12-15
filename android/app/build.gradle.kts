import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// LM2-4 : signature de recette de l'app revendeur et technicien.
//
// Le fichier android/key.properties désigne la clé de RECETTE. Il n'est jamais
// commité (voir android/.gitignore) : seul android/key.properties.exemple l'est,
// pour dire quels champs il doit contenir. La clé de production ne passe jamais
// par ici.
//
// Sans ce fichier, la construction release retombe sur la clé de débogage et le
// dit dans le journal. C'est ce point qui manquait : jusqu'ici, un APK signé en
// débogage ressemblait en tout point à un APK de recette.
val proprietesCle = Properties().apply {
    val fichier = rootProject.file("key.properties")
    if (fichier.exists()) fichier.inputStream().use { load(it) }
}
val cleRecettePresente = proprietesCle.getProperty("storeFile") != null

android {
    namespace = "com.socaf.socaf_license"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.socaf.socaf_license"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (cleRecettePresente) {
            create("recette") {
                // Les valeurs viennent du fichier hors dépôt, jamais d'ici.
                storeFile = file(proprietesCle.getProperty("storeFile"))
                storePassword = proprietesCle.getProperty("storePassword")
                keyAlias = proprietesCle.getProperty("keyAlias")
                keyPassword = proprietesCle.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (cleRecettePresente) {
                signingConfigs.getByName("recette")
            } else if (project.hasProperty("autoriserCleDebogage")) {
                // Le développeur a demandé ce cas en toute connaissance de cause,
                // pour essayer une version release sans la clé de recette.
                // println, et non logger.warn : « flutter build » avale les
                // avertissements de Gradle, ce qui est précisément la raison
                // pour laquelle un APK de débogage a pu passer pour un APK de
                // recette le 14/12.
                println("ATTENTION : APK signé avec la clé de débogage. Ce n'est PAS un APK de recette.")
                signingConfigs.getByName("debug")
            } else {
                // Le coeur de LM2-4 : plutôt qu'un avertissement que personne ne
                // lit, la construction s'arrête. Un APK de recette est signé par
                // la clé de recette, ou il n'existe pas.
                throw GradleException(
                    "Impossible de construire un APK de recette : android/key.properties est absent.\n" +
                    "  - Pour un APK de recette : copiez android/key.properties.exemple en android/key.properties\n" +
                    "    et renseignez la clé de recette (elle reste hors du dépôt).\n" +
                    "  - Pour essayer une version release sans cette clé, demandez-le explicitement :\n" +
                    "    ORG_GRADLE_PROJECT_autoriserCleDebogage=true flutter build apk --release\n" +
                    "  L'APK obtenu porte alors « CN=Android Debug » : ce n'est pas un APK de recette."
                )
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
