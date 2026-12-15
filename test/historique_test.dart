import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:socaf_license/core/license_core.dart';
import 'package:socaf_license/core/vault.dart';

void main() {
  // LM2-2. L'historique doit montrer client, formule, date et état. La formule
  // est le seul des quatre qui manquait : ces tests disent comment elle arrive.

  /// Fabrique une vraie clé SW2 dont la charge utile porte [formule].
  Future<String> cleAvecFormule(String formule) {
    final identite = ResellerIdentity(
      id: 'test0001',
      name: 'Revendeur Test',
      seed: Uint8List.fromList(List<int>.filled(32, 7)),
      cert: 'Y29ycHM.c2ln',
    );
    return signAsReseller(identite, {'v': 1, 'plan': formule, 'machine': 'A1B2C-3D4E5-6F7A8-9B0C1'});
  }

  HistoryEntry entree({String? plan, String cle = 'SW2.peu-importe'}) => HistoryEntry(
      date: '2026-12-15',
      customer: 'Ets KONE',
      machine: 'A1B2C-3D4E5-6F7A8-9B0C1',
      expires: null,
      key: cle,
      plan: plan);

  test("la formule enregistrée à l'émission est celle qui est montrée", () {
    expect(entree(plan: 'cloud').formule, 'cloud');
  });

  test('une licence émise avant LM2-2 retrouve sa formule dans sa clé', () async {
    // Les téléphones en service ont un historique sans le champ « plan ».
    final ancienne = HistoryEntry.fromMap({
      'date': '2026-12-10',
      'customer': 'Ets KONE',
      'machine': 'A1B2C-3D4E5-6F7A8-9B0C1',
      'expires': null,
      'key': await cleAvecFormule('pro'),
    });
    expect(ancienne.plan, isNull);
    expect(ancienne.formule, 'pro');
  });

  test("une clé illisible ne fait pas tomber l'écran d'historique", () {
    expect(chargeUtileSansControle('ceci-n-est-pas-une-cle'), isNull);
    expect(entree(cle: 'ceci-n-est-pas-une-cle').formule, 'formule inconnue');
  });

  test('la formule survit au passage à « transmise »', () {
    final marquee = entree(plan: 'enterprise').marquee;
    expect(marquee.formule, 'enterprise');
    expect(marquee.transmise, isTrue);
  });

  test("la formule est enregistrée dans le coffre, pas seulement affichée", () {
    // Sans cela, elle serait reperdue au prochain démarrage.
    expect(entree(plan: 'local').toMap()['plan'], 'local');
  });
}
