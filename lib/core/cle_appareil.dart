// La clé du téléphone : créée sur l'appareil, gardée dans le coffre, jamais envoyée.
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// La paire de clés Ed25519 que le téléphone crée pour lui-même.
///
/// LM1-1. Jusqu'ici la clé privée du revendeur était fabriquée sur le PC
/// fournisseur par `license_generator.py reseller-add`, puis transmise dans un
/// fichier `.reseller.json` : une clé privée qui voyage est une clé perdue.
/// Ici elle naît sur l'appareil. Seule la clé publique en sort, pour aller
/// chercher le certificat au CRM (LM1-3).
class CleAppareil {
  /// [graine] : les 32 octets secrets, tels qu'ils sont rangés dans le coffre.
  CleAppareil(this.graine) {
    // Ed25519 ne travaille qu'avec une graine de 32 octets : tout le reste est
    // une donnée abîmée, et on préfère le dire ici plutôt qu'à la signature.
    if (graine.length != 32) {
      throw ArgumentError('La graine de la clé doit faire 32 octets.');
    }
  }

  /// Tire une clé neuve de l'aléa du système.
  ///
  /// À n'appeler qu'une fois par téléphone : [Vault.cleAppareil] s'en charge.
  static Future<CleAppareil> creer() async {
    // newKeyPair() puise dans le générateur aléatoire sûr de la plateforme.
    final paire = await Ed25519().newKeyPair();
    // Pour Ed25519, la clé privée EST la graine de 32 octets.
    final graine = await paire.extractPrivateKeyBytes();
    return CleAppareil(Uint8List.fromList(graine));
  }

  /// Les 32 octets secrets. Ils ne quittent jamais le téléphone.
  final Uint8List graine;

  /// Reconstruit la paire complète à partir de la graine.
  ///
  /// On la reconstruit à chaque usage plutôt que de la garder en mémoire :
  /// le secret ne traîne pas dans l'application entre deux signatures.
  Future<SimpleKeyPair> paire() => Ed25519().newKeyPairFromSeed(graine);

  /// La clé publique en base64, dans la forme attendue par le champ `pub` du
  /// certificat (voir `ResellerIdentity.verifyConsistency`).
  ///
  /// C'est la seule partie de la clé que l'on envoie au CRM.
  Future<String> clePubliqueB64() async {
    // On repart de la graine : la clé publique se redéduit, elle ne se stocke pas.
    final publique = await (await paire()).extractPublicKey();
    return base64.encode(publique.bytes);
  }
}
