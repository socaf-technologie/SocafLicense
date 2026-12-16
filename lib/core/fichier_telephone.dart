// LM1-8 : écrire un fichier là où un PC le voit quand le téléphone est branché.
import 'package:flutter/services.dart';

/// Le fichier n'a pas pu être écrit, avec la raison rendue par le téléphone.
class ErreurEnregistrement implements Exception {
  /// [message] est destiné à l'opérateur, pas au journal.
  ErreurEnregistrement(this.message);

  /// Ce qu'on montre à l'écran.
  final String message;

  @override
  String toString() => message;
}

/// Le pont vers le téléphone, du côté Dart.
///
/// LM1-8. Le technicien active SocafWeigh chez un client sans internet :
/// « partager » ne lui sert à rien, il branche le téléphone au PC. Le fichier
/// doit donc aller dans un dossier public, visible par câble, et non dans le
/// dossier privé de l'app.
class FichierTelephone {
  /// [canal] n'est remplacé qu'en test ; en vrai c'est celui de MainActivity.
  const FichierTelephone([this.canal = const MethodChannel('socaf/fichiers')]);

  /// Le canal qui parle au code Android.
  final MethodChannel canal;

  /// Écrit [contenu] dans « Téléchargements/SocafWeigh/[nom] ».
  ///
  /// Rend le chemin tel que la personne le verra sur son PC, pour qu'on puisse
  /// le lui dire. Lève [ErreurEnregistrement] si le téléphone refuse.
  Future<String> enregistrerDansTelechargements({required String nom, required String contenu}) async {
    try {
      final chemin = await canal.invokeMethod<String>(
          'enregistrerDansTelechargements', {'nom': nom, 'contenu': contenu});
      // Un canal qui rend null sans erreur ne devrait pas arriver ; on ne
      // laisse pas pour autant l'écran annoncer un succès vide.
      if (chemin == null) throw ErreurEnregistrement("Le téléphone n'a pas dit où le fichier a été écrit.");
      return chemin;
    } on PlatformException catch (erreur) {
      throw ErreurEnregistrement(erreur.message ?? "Le fichier n'a pas pu être enregistré.");
    } on MissingPluginException {
      // Sur un poste de développement ou un test de widget, le canal n'existe
      // pas : on le dit franchement plutôt que de faire croire à un succès.
      throw ErreurEnregistrement("L'enregistrement n'est possible que sur le téléphone.");
    }
  }
}
