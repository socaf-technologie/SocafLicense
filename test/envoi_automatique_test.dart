// LM1-6 : la file part seule, une fois à la fois, sans jamais gêner.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:socaf_license/core/crm.dart';
import 'package:socaf_license/core/envoi_automatique.dart';
import 'package:socaf_license/core/vault.dart';

/// Un coffre de laboratoire : l'historique et la session en mémoire.
class CoffreEnMemoire implements Vault {
  CoffreEnMemoire(this._entrees, {this.connecte = true});

  List<HistoryEntry> _entrees;

  /// Faux pour jouer le cas « personne n'est connecté ».
  final bool connecte;

  @override
  Future<List<HistoryEntry>> history() async => _entrees;

  @override
  Future<List<HistoryEntry>> aEnvoyer() async => _entrees.where((e) => !e.transmise).toList();

  @override
  Future<void> marquerTransmise(String cle) async {
    _entrees = [for (final e in _entrees) e.key == cle ? e.marquee : e];
  }

  @override
  Future<({Jetons jetons, CompteApp compte})?> chargerSession() async => connecte
      ? (
          jetons: Jetons(acces: 'jeton-acces', renouvellement: 'jeton-long'),
          compte: CompteApp(
              identifiant: 'a.cisse',
              nom: 'Aminata Cissé',
              role: 'revendeur',
              actif: true,
              revendeurId: 'R1',
              revendeurNom: 'SOCAF interne',
              revendeurRevoque: false),
        )
      : null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

HistoryEntry entree(String client, String cle) =>
    HistoryEntry(date: '2026-12-16', customer: client, machine: 'A1B2C-3D4E5-6F7A8-9B0C1', expires: null, key: cle);

void main() {
  // Le CRM de laboratoire : il note les clés reçues, comme dans LM1-4.
  late HttpServer serveur;
  late List<String> recues;
  // Le temps que met le serveur à répondre : sert à faire se chevaucher
  // deux déclenchements.
  var lenteur = Duration.zero;

  setUp(() async {
    recues = [];
    lenteur = Duration.zero;
    serveur = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    serveur.listen((requete) async {
      final texte = await utf8.decoder.bind(requete).join();
      if (texte.isNotEmpty) recues.add((jsonDecode(texte) as Map<String, dynamic>)['cle'] as String);
      if (lenteur > Duration.zero) await Future<void>.delayed(lenteur);
      requete.response.statusCode = 201;
      requete.response.headers.contentType = ContentType.json;
      requete.response.write('{}');
      await requete.response.close();
    });
  });

  tearDown(() async => serveur.close(force: true));

  /// Un envoyeur qui vise le serveur de laboratoire.
  EnvoiAutomatique enLigne(CoffreEnMemoire coffre) =>
      EnvoiAutomatique(coffre, fabriqueCrm: () => Crm(adresse: 'http://127.0.0.1:${serveur.port}'));

  /// Un envoyeur dont le CRM est injoignable : le port 1 n'écoute jamais.
  EnvoiAutomatique horsReseau(CoffreEnMemoire coffre) =>
      EnvoiAutomatique(coffre, fabriqueCrm: () => Crm(adresse: 'http://127.0.0.1:1'));

  test("hors réseau la licence reste en attente, puis part seule au retour du réseau", () async {
    // Le parcours demandé par la fiche : une licence émise hors réseau, le
    // réseau revient, et elle devient « transmise » sans que personne appuie.
    final coffre = CoffreEnMemoire([entree('Ets KONE', 'SW2.a')]);

    final horsLigne = await horsReseau(coffre).declencher();
    expect(horsLigne.aPasse, isTrue, reason: 'le passage a eu lieu, il a seulement échoué à joindre le CRM');
    expect(horsLigne.resultat!.reseauCoupe, isTrue);
    expect(horsLigne.resultat!.transmises, 0);
    expect((await coffre.aEnvoyer()).length, 1, reason: 'la file reste entière');

    // Le réseau revient : c'est le même déclenchement, sans appui.
    final retour = await enLigne(coffre).declencher();
    expect(retour.resultat!.transmises, 1);
    expect(recues, ['SW2.a']);
    expect(await coffre.aEnvoyer(), isEmpty);
    expect((await coffre.history()).single.transmise, isTrue);
  });

  test('deux déclenchements qui se croisent ne donnent quand même qu\'un envoi', () async {
    // Le cas réel : une émission déclenche un envoi, et le retour au premier
    // plan en déclenche un autre pendant que le premier court.
    lenteur = const Duration(milliseconds: 120);
    final coffre = CoffreEnMemoire([entree('Ets KONE', 'SW2.a'), entree('Agri Bouaké', 'SW2.b')]);
    final envoyeur = enLigne(coffre);

    final premier = envoyeur.declencher();
    // Le second tombe pendant que le premier parle encore au CRM.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final second = await envoyeur.declencher();
    final resultatPremier = await premier;

    expect(second.aPasse, isFalse);
    expect(second.motif, MotifSansPassage.dejaEnCours);
    expect(resultatPremier.resultat!.transmises, 2);
    // Chaque licence n'a été présentée qu'une fois au registre.
    expect(recues, ['SW2.a', 'SW2.b']);
  });

  test('le garde se relève après le passage', () async {
    final coffre = CoffreEnMemoire([entree('Ets KONE', 'SW2.a')]);
    final envoyeur = enLigne(coffre);
    expect(envoyeur.enCours, isFalse);
    await envoyeur.declencher();
    expect(envoyeur.enCours, isFalse, reason: 'sinon plus aucun envoi ne partirait de la journée');
    // Un second déclenchement passe, et ne retrouve rien à envoyer.
    final suivant = await envoyeur.declencher();
    expect(suivant.aPasse, isTrue);
    expect(suivant.resultat!.transmises, 0);
  });

  test("sans session, rien n'est tenté et la file est intacte", () async {
    final coffre = CoffreEnMemoire([entree('Ets KONE', 'SW2.a')], connecte: false);
    final declenchement = await enLigne(coffre).declencher();
    expect(declenchement.aPasse, isFalse);
    expect(declenchement.motif, MotifSansPassage.pasDeSession);
    expect(recues, isEmpty);
    expect((await coffre.aEnvoyer()).length, 1);
  });

  test("un ennui du coffre ne remonte pas : l'émission ne doit jamais être bloquée", () async {
    // Un coffre qui casse : declencher le tait et rend « echec ».
    final declenchement = await EnvoiAutomatique(CoffreQuiCasse()).declencher();
    expect(declenchement.aPasse, isFalse);
    expect(declenchement.motif, MotifSansPassage.echec);
  });
}

/// Un coffre dont la lecture de session échoue.
class CoffreQuiCasse implements Vault {
  @override
  Future<({Jetons jetons, CompteApp compte})?> chargerSession() async => throw StateError('coffre illisible');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
