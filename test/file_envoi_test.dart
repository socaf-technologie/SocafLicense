import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:socaf_license/core/crm.dart';
import 'package:socaf_license/core/file_envoi.dart';
import 'package:socaf_license/core/vault.dart';

/// Un coffre de laboratoire : l'historique en mémoire, sans Keystore.
class VaultEnMemoire implements Vault {
  VaultEnMemoire(this._entrees);
  List<HistoryEntry> _entrees;

  @override
  Future<List<HistoryEntry>> history() async => _entrees;

  @override
  Future<List<HistoryEntry>> aEnvoyer() async => _entrees.where((e) => !e.transmise).toList();

  @override
  Future<void> marquerTransmise(String cle) async {
    _entrees = [for (final e in _entrees) e.key == cle ? e.marquee : e];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

HistoryEntry entree(String client, String cle) =>
    HistoryEntry(date: '2026-12-15', customer: client, machine: 'A1B2C-3D4E5-6F7A8-9B0C1', expires: null, key: cle);

void main() {
  // LM1-4. Le serveur local rend ce que le contrat annonce : 201 enregistrée,
  // 200 déjà connue, 422 refusée avec son motif.
  late HttpServer serveur;
  late Crm crm;
  late int code;
  late Object corps;
  var recues = <String>[];

  setUp(() async {
    code = 201;
    corps = {};
    recues = [];
    serveur = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    serveur.listen((requete) async {
      final texte = await utf8.decoder.bind(requete).join();
      if (texte.isNotEmpty) recues.add((jsonDecode(texte) as Map<String, dynamic>)['cle'] as String);
      requete.response.statusCode = code;
      requete.response.headers.contentType = ContentType.json;
      requete.response.write(jsonEncode(corps));
      await requete.response.close();
    });
    crm = Crm(adresse: 'http://127.0.0.1:${serveur.port}');
  });

  tearDown(() async {
    crm.fermer();
    await serveur.close(force: true);
  });

  test('les licences en attente partent et passent à transmise', () async {
    final coffre = VaultEnMemoire([entree('Ets KONE', 'SW2.a'), entree('Agri Bouaké', 'SW2.b')]);
    final resultat = await FileEnvoi(coffre, crm).vider('jeton-acces');
    expect(resultat.transmises, 2);
    expect(resultat.toutEstPasse, isTrue);
    expect(recues, ['SW2.a', 'SW2.b']);
    expect(await coffre.aEnvoyer(), isEmpty);
  });

  test('une licence déjà connue du CRM (200) compte comme transmise', () async {
    code = 200; // Le contrat : rejouer la file ne crée pas de doublon.
    final coffre = VaultEnMemoire([entree('Ets KONE', 'SW2.a')]);
    expect((await FileEnvoi(coffre, crm).vider('jeton-acces')).transmises, 1);
    expect(await coffre.aEnvoyer(), isEmpty);
  });

  test('un refus 422 garde la licence dans la file et montre son motif', () async {
    code = 422;
    corps = {'detail': 'Clé de licence invalide (signature incorrecte).', 'status': 422};
    final coffre = VaultEnMemoire([entree('Ets KONE', 'SW2.a')]);
    final resultat = await FileEnvoi(coffre, crm).vider('jeton-acces');
    expect(resultat.transmises, 0);
    // Le motif du serveur est repris mot pour mot, précédé du client.
    expect(resultat.refusees, ['Ets KONE : Clé de licence invalide (signature incorrecte).']);
    // Un refus demande une décision : la licence ne disparaît pas.
    expect((await coffre.aEnvoyer()).length, 1);
  });

  test('sans réseau, la file reste entière et ce n\'est pas un refus', () async {
    final coffre = VaultEnMemoire([entree('Ets KONE', 'SW2.a'), entree('Agri Bouaké', 'SW2.b')]);
    final horsLigne = Crm(adresse: 'http://127.0.0.1:1');
    final resultat = await FileEnvoi(coffre, horsLigne).vider('jeton-acces');
    expect(resultat.reseauCoupe, isTrue);
    expect(resultat.refusees, isEmpty);
    expect((await coffre.aEnvoyer()).length, 2);
    horsLigne.fermer();
  });

  test('un historique écrit avant LM1-4 est relu comme à envoyer', () {
    // Les téléphones déjà en service n'ont pas le champ « transmise ».
    final ancienne = HistoryEntry.fromMap({
      'date': '2026-12-10',
      'customer': 'Ets KONE',
      'machine': 'A1B2C-3D4E5-6F7A8-9B0C1',
      'expires': null,
      'key': 'SW2.ancienne',
    });
    expect(ancienne.transmise, isFalse);
  });
}
