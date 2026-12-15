// La file des licences à envoyer au registre du CRM.
import 'crm.dart';
import 'vault.dart';

/// Ce qu'un passage de la file a donné.
///
/// LM1-4. [transmises] ont atteint le registre. [refusees] portent, pour
/// chacune, le motif rendu par le CRM. [reseauCoupe] dit que le passage s'est
/// arrêté faute de réseau : les licences restantes sont intactes.
class ResultatEnvoi {
  /// Construit le compte rendu d'un passage.
  ResultatEnvoi({required this.transmises, required this.refusees, required this.reseauCoupe});

  /// Le nombre de licences enregistrées au registre.
  final int transmises;

  /// Les refus, déjà écrits pour l'opérateur : « client : motif ».
  final List<String> refusees;

  /// Vrai si le passage s'est interrompu faute de réseau.
  final bool reseauCoupe;

  /// Vrai quand il n'y a rien à dire à l'opérateur.
  bool get toutEstPasse => refusees.isEmpty && !reseauCoupe;
}

/// Envoie au CRM les licences émises hors réseau.
class FileEnvoi {
  /// [vault] garde la file ; [crm] parle au registre.
  FileEnvoi(this.vault, this.crm);

  /// Le coffre, où la file est rangée.
  final Vault vault;

  /// Le client du CRM.
  final Crm crm;

  /// Envoie tout ce qui attend, avec le jeton d'accès de la session.
  ///
  /// Une licence déjà connue du CRM rend 200 : la rejouer est sans danger,
  /// c'est pourquoi on peut appeler cette méthode à chaque retour du réseau.
  Future<ResultatEnvoi> vider(String jetonAcces) async {
    final attente = await vault.aEnvoyer();
    var transmises = 0;
    final refusees = <String>[];
    for (final licence in attente) {
      try {
        await crm.envoyerLicence(jetonAcces, licence.key);
        // Marquée seulement après l'accord du CRM : en cas de coupure au
        // mauvais moment, la licence repart au prochain passage.
        await vault.marquerTransmise(licence.key);
        transmises += 1;
      } on ErreurCrm catch (erreur) {
        // Plus de réseau : on s'arrête, la file reste entière.
        if (erreur.reseau) {
          return ResultatEnvoi(transmises: transmises, refusees: refusees, reseauCoupe: true);
        }
        // Un refus ne disparaît pas tout seul : la licence reste dans la file
        // et son motif est montré, car il demande une décision humaine.
        refusees.add('${licence.customer} : $erreur');
      }
    }
    return ResultatEnvoi(transmises: transmises, refusees: refusees, reseauCoupe: false);
  }
}
