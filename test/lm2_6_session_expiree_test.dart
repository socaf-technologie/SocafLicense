// LM2-6 : le technicien passe la journée hors réseau, son jeton d'accès meurt,
// et ses licences doivent tout de même monter au CRM sans qu'il appuie.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:socaf_license/core/crm.dart';
import 'package:socaf_license/core/envoi_automatique.dart';
import 'package:socaf_license/core/file_envoi.dart';
import 'package:socaf_license/core/vault.dart';

/// Un coffre de laboratoire qui sait aussi ce qu'on fait de sa session.
class CoffreEnMemoire implements Vault {
  CoffreEnMemoire(this._entrees, {this.acces = 'jeton-perime', this.renouvellement = 'long-valable'});

  List<HistoryEntry> _entrees;
  String acces;
  String renouvellement;

  /// Vrai dès que la session a été effacée.
  bool sessionOubliee = false;

  /// Les jetons successivement rangés par l'app.
  final List<String> jetonsEnregistres = [];

  @override
  Future<List<HistoryEntry>> history() async => _entrees;

  @override
  Future<List<HistoryEntry>> aEnvoyer() async => _entrees.where((e) => !e.transmise).toList();

  @override
  Future<void> marquerTransmise(String cle) async {
    _entrees = [for (final e in _entrees) e.key == cle ? e.marquee : e];
  }

  @override
  Future<({Jetons jetons, CompteApp compte})?> chargerSession() async => sessionOubliee
      ? null
      : (
          jetons: Jetons(acces: acces, renouvellement: renouvellement),
          compte: CompteApp(
              identifiant: 'technicien.test@socaftechnologies.com',
              nom: 'Technicien test',
              role: 'technicien',
              actif: true,
              revendeurId: 'R1',
              revendeurNom: 'SOCAF interne',
              revendeurRevoque: false),
        );

  @override
  Future<void> enregistrerSession(Jetons jetons, CompteApp compte) async {
    jetonsEnregistres.add(jetons.acces);
    acces = jetons.acces;
    renouvellement = jetons.renouvellement;
  }

  @override
  Future<void> oublierSession() async => sessionOubliee = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

HistoryEntry entree(String client, String cle) =>
    HistoryEntry(date: '2026-12-17', customer: client, machine: 'ADA78-58594-464B4-0AC90', expires: null, key: cle);

void main() {
  // Le CRM de laboratoire : il n'accepte qu'un jeton d'accès à la fois, et
  // rend un couple neuf à qui présente le bon jeton long.
  late HttpServer serveur;
  late List<String> recues;
  late List<String> cheminsRecus;
  var jetonAccepte = 'jeton-neuf';
  var jetonLongAccepte = 'long-valable';
  var couperAuRenouvellement = false;

  setUp(() async {
    recues = [];
    cheminsRecus = [];
    jetonAccepte = 'jeton-neuf';
    jetonLongAccepte = 'long-valable';
    couperAuRenouvellement = false;
    serveur = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    serveur.listen((requete) async {
      cheminsRecus.add(requete.uri.path);
      final texte = await utf8.decoder.bind(requete).join();
      final corps = texte.isEmpty ? <String, dynamic>{} : jsonDecode(texte) as Map<String, dynamic>;

      if (requete.uri.path == '/api/token/refresh') {
        if (couperAuRenouvellement) {
          // Le réseau tombe au pire moment : la réponse n'arrivera jamais.
          (await requete.response.detachSocket()).destroy();
          return;
        }
        final presente = corps['refresh_token'];
        if (presente != jetonLongAccepte) {
          requete.response.statusCode = 401;
          requete.response.headers.contentType = ContentType.json;
          requete.response.write(jsonEncode({'code': 401, 'message': 'An authentication exception occurred.'}));
          await requete.response.close();
          return;
        }
        requete.response.statusCode = 200;
        requete.response.headers.contentType = ContentType.json;
        requete.response.write(jsonEncode({'token': 'jeton-neuf', 'refresh_token': 'long-neuf'}));
        await requete.response.close();
        return;
      }

      // Les licences : le jeton périmé est refusé par un 401, comme le contrat.
      final entete = requete.headers.value(HttpHeaders.authorizationHeader);
      if (entete != 'Bearer $jetonAccepte') {
        requete.response.statusCode = 401;
        requete.response.headers.contentType = ContentType.json;
        requete.response.write(jsonEncode({'code': 401, 'message': 'Expired JWT Token'}));
        await requete.response.close();
        return;
      }
      recues.add(corps['cle'] as String);
      requete.response.statusCode = 201;
      requete.response.headers.contentType = ContentType.json;
      requete.response.write('{}');
      await requete.response.close();
    });
  });

  tearDown(() async => serveur.close(force: true));

  Crm crmDuLabo() => Crm(adresse: 'http://127.0.0.1:${serveur.port}');
  EnvoiAutomatique envoyeur(CoffreEnMemoire coffre) => EnvoiAutomatique(coffre, fabriqueCrm: crmDuLabo);

  // ---- le renouvellement, côté contrat ----------------------------------

  test('le renouvellement présente le jeton long au chemin du contrat', () async {
    final crm = crmDuLabo();
    addTearDown(crm.fermer);
    final neufs = await crm.renouveler('long-valable');
    expect(cheminsRecus, ['/api/token/refresh']);
    expect(neufs.acces, 'jeton-neuf');
    expect(neufs.renouvellement, 'long-neuf');
  });

  test('un jeton long mort rend une SessionExpiree, pas un refus ordinaire', () async {
    final crm = crmDuLabo();
    addTearDown(crm.fermer);
    await expectLater(crm.renouveler('long-mort'), throwsA(isA<SessionExpiree>()));
  });

  // ---- la file s'arrête sur un jeton mort, sans rien perdre --------------

  test('un 401 arrête le passage et laisse la file entière', () async {
    final coffre = CoffreEnMemoire([entree('Ets KONE', 'SW2.a'), entree('Ets DIALLO', 'SW2.b')]);
    final crm = crmDuLabo();
    addTearDown(crm.fermer);

    final resultat = await FileEnvoi(coffre, crm).vider('jeton-perime');

    expect(resultat.sessionExpiree, isTrue);
    expect(resultat.transmises, 0);
    expect(resultat.refusees, isEmpty, reason: "ce n'est pas la licence qui est refusée, c'est le jeton");
    expect(resultat.toutEstPasse, isFalse);
    expect((await coffre.aEnvoyer()).length, 2, reason: 'aucune licence ne doit être perdue');
    expect(recues, isEmpty);
  });

  // ---- le cœur de LM2-6 --------------------------------------------------

  test('le jeton périmé se renouvelle seul et les licences partent sans personne', () async {
    // Le parcours de la fiche : licences émises hors réseau, journée passée,
    // jeton d'accès mort. Au retour du réseau, rien ne doit être appuyé.
    final coffre = CoffreEnMemoire([entree('Ets KONE', 'SW2.a'), entree('Ets DIALLO', 'SW2.b')]);

    final declenchement = await envoyeur(coffre).declencher();

    expect(declenchement.aPasse, isTrue);
    expect(declenchement.resultat!.transmises, 2);
    expect(declenchement.resultat!.sessionExpiree, isFalse, reason: 'le second passage a eu un jeton valable');
    expect(recues, ['SW2.a', 'SW2.b']);
    expect(await coffre.aEnvoyer(), isEmpty);
    expect(coffre.sessionOubliee, isFalse, reason: 'la session a été renouvelée, pas perdue');
    expect(coffre.jetonsEnregistres, ['jeton-neuf'], reason: 'le couple neuf est rangé pour la prochaine fois');
    expect(cheminsRecus, contains('/api/token/refresh'));
  });

  test('le renouvellement n\'est tenté qu\'une fois, pas une par licence', () async {
    final coffre = CoffreEnMemoire([entree('A', 'SW2.a'), entree('B', 'SW2.b'), entree('C', 'SW2.c')]);
    await envoyeur(coffre).declencher();
    expect(cheminsRecus.where((c) => c == '/api/token/refresh').length, 1);
  });

  // ---- quand plus rien ne peut être renouvelé ----------------------------

  test('jeton long mort : la session est effacée et la file reste entière', () async {
    // Sans cela, l'app affiche « Reconnectez-vous » et n'offre aucun moyen de
    // le faire : c'est le piège que LM2-6 a mis au jour.
    final coffre = CoffreEnMemoire([entree('Ets KONE', 'SW2.a')], renouvellement: 'long-mort');

    final declenchement = await envoyeur(coffre).declencher();

    expect(declenchement.aPasse, isFalse);
    expect(declenchement.motif, MotifSansPassage.sessionPerdue);
    expect(coffre.sessionOubliee, isTrue, reason: "l'écran de connexion doit pouvoir revenir");
    expect((await coffre.aEnvoyer()).length, 1, reason: 'la licence du client ne doit jamais être perdue');
    expect(recues, isEmpty);
  });

  test('une coupure pendant le renouvellement n\'efface pas la session', () async {
    // Un réseau qui tombe n'apprend rien sur la validité du jeton long : il
    // serait faux de déconnecter l'opérateur pour si peu.
    couperAuRenouvellement = true;
    final coffre = CoffreEnMemoire([entree('Ets KONE', 'SW2.a')]);

    final declenchement = await envoyeur(coffre).declencher();

    expect(coffre.sessionOubliee, isFalse);
    expect((await coffre.aEnvoyer()).length, 1);
    expect(declenchement.motif, isNot(MotifSansPassage.sessionPerdue));
  });
}
