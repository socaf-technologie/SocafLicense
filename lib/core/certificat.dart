// LM1-3 : recevoir son certificat du CRM, le vérifier, le ranger.
import 'crm.dart';
import 'license_core.dart';
import 'vault.dart';

/// Demande au CRM un certificat pour la clé de ce téléphone, et le range.
///
/// Appelée à chaque connexion : le contrat dit que le certificat a une durée
/// limitée et qu'un nouvel appel en rend un neuf pour la même clé. Le téléphone
/// garde donc la même clé toute sa vie et ne renouvelle que le certificat.
///
/// Le téléphone n'envoie que sa **clé publique** : la graine privée reste dans
/// le coffre adossé au Keystore et ne quitte jamais l'appareil.
///
/// Lève une [ErreurCrm] si le CRM refuse — un [RefusDeDroits] si le refus est
/// définitif — et une [LicenseException] si le certificat reçu ne correspond
/// pas à la clé de ce téléphone.
Future<ResellerIdentity> recevoirCertificat(Crm crm, Vault vault, String jetonAcces) async {
  // La clé existe depuis la première ouverture (LM1-1) ; sinon elle est créée.
  final cle = await vault.cleAppareil();
  final recu = await crm.demanderCertificat(jetonAcces, await cle.clePubliqueB64());
  final identite = ResellerIdentity(
    id: recu.revendeurId,
    name: recu.nom,
    seed: cle.graine,
    cert: recu.certificat,
  );
  // Contrôle déjà présent avant LM1-3 : la clé privée correspond-elle à la clé
  // publique que le CRM vient de certifier ? Un certificat qui ne correspond
  // pas ne vaut rien, et mieux vaut le dire à la connexion qu'à l'émission.
  await identite.verifyConsistency();
  await vault.saveIdentity(identite);
  return identite;
}
