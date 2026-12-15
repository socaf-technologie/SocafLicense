import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socaf_license/core/cle_appareil.dart';

void main() {
  // LM1-1. La clé est créée sur le téléphone : ces tests disent ce que
  // « créée sur le téléphone » doit vouloir dire, sans jamais la faire sortir.

  test('une clé neuve a une graine de 32 octets', () async {
    final cle = await CleAppareil.creer();
    expect(cle.graine.length, 32);
  });

  test('deux créations ne donnent jamais la même clé', () async {
    final premiere = await CleAppareil.creer();
    final seconde = await CleAppareil.creer();
    // Si l'aléa du système était mal branché, les deux graines seraient égales.
    expect(base64.encode(premiere.graine), isNot(base64.encode(seconde.graine)));
  });

  test('une graine qui ne fait pas 32 octets est refusée', () {
    expect(() => CleAppareil(Uint8List(16)), throwsArgumentError);
  });

  test('la clé publique se redéduit de la graine, toujours identique', () async {
    final cle = await CleAppareil.creer();
    // Même graine rechargée du coffre : même clé publique, sinon le certificat
    // délivré par le CRM ne correspondrait plus à la clé après un redémarrage.
    final rechargee = CleAppareil(cle.graine);
    expect(await rechargee.clePubliqueB64(), await cle.clePubliqueB64());
    expect(base64.decode(await cle.clePubliqueB64()).length, 32);
  });

  test('une signature faite avec cette clé se vérifie avec sa clé publique', () async {
    final cle = await CleAppareil.creer();
    final algorithme = Ed25519();
    final texte = utf8.encode('SW2.essai-lm1-1');
    // C'est exactement ce que fait signAsReseller : signer avec la paire tirée
    // de la graine. La licence émise doit se vérifier avec la clé certifiée.
    final signature = await algorithme.sign(texte, keyPair: await cle.paire());
    final publique = SimplePublicKey(
      base64.decode(await cle.clePubliqueB64()),
      type: KeyPairType.ed25519,
    );
    expect(await algorithme.verify(texte, signature: Signature(signature.bytes, publicKey: publique)), isTrue);
  });
}
