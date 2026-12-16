package com.socaf.socaf_license

import android.content.ContentValues
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // no screenshots or screen recording: the screens show licence keys
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    // LM1-8 : enregistrer le fichier .lic là où un PC le voit par câble.
    //
    // Le partage existant passe par une autre application ; le technicien, lui,
    // est chez un client sans internet et branche le téléphone. Il faut donc un
    // dossier public, et « Téléchargements » est celui que tous les
    // explorateurs montrent.
    //
    // Pourquoi du Kotlin plutôt qu'un paquet : depuis Android 10, une
    // application n'écrit plus directement dans un dossier public, elle passe
    // par MediaStore. Les paquets qui le font pour nous sont des dépendances
    // nouvelles, et R15 les interdit sans accord écrit. Ces quelques lignes
    // évitent d'en demander une.
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "socaf/fichiers")
            .setMethodCallHandler { appel, reponse ->
                if (appel.method != "enregistrerDansTelechargements") {
                    reponse.notImplemented()
                    return@setMethodCallHandler
                }
                val nom = appel.argument<String>("nom")
                val contenu = appel.argument<String>("contenu")
                if (nom == null || contenu == null) {
                    reponse.error("arguments", "nom et contenu sont obligatoires", null)
                    return@setMethodCallHandler
                }
                try {
                    reponse.success(enregistrer(nom, contenu))
                } catch (erreur: Exception) {
                    // Le message remonte tel quel : l'opérateur doit pouvoir le
                    // lire à son client, et nous le retrouver dans un relevé.
                    reponse.error("ecriture", erreur.message ?: "écriture impossible", null)
                }
            }
    }

    /// Écrit le fichier et rend le chemin que la personne verra sur son PC.
    private fun enregistrer(nom: String, contenu: String): String {
        val sousDossier = Environment.DIRECTORY_DOWNLOADS + "/SocafWeigh"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val valeurs = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, nom)
                put(MediaStore.Downloads.MIME_TYPE, "application/octet-stream")
                put(MediaStore.Downloads.RELATIVE_PATH, sousDossier)
                // Tant que le fichier est « en attente », rien d'autre ne le
                // voit : il n'apparaît qu'une fois écrit en entier.
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolveur = contentResolver
            val uri = resolveur.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, valeurs)
                ?: throw IllegalStateException("Le dossier Téléchargements a refusé le fichier.")
            resolveur.openOutputStream(uri).use { flux ->
                flux ?: throw IllegalStateException("Le fichier n'a pas pu être ouvert en écriture.")
                flux.write(contenu.toByteArray())
            }
            valeurs.clear()
            valeurs.put(MediaStore.Downloads.IS_PENDING, 0)
            resolveur.update(uri, valeurs, null, null)
        } else {
            // Avant Android 10, le dossier s'écrit directement.
            val dossier = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "SocafWeigh")
            dossier.mkdirs()
            File(dossier, nom).writeText(contenu)
        }
        return "$sousDossier/$nom"
    }
}
