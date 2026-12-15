import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:socaf_license/core/crm.dart';

void main() {
  // LM1-2. Un serveur local rend les réponses d'exemple du contrat
  // licences-admin.openapi.yaml : ce sont elles qui font foi, pas mon souvenir.
  late HttpServer serveur;
  late Crm crm;
  // Ce que le prochain appel doit rendre : code et corps.
  late int code;
  late Object corps;
  // Ce que le serveur a reçu, pour vérifier ce que l'app envoie vraiment.
  String? autorisationRecue;
  Map<String, dynamic>? corpsRecu;

  setUp(() async {
    code = 200;
    corps = {};
    serveur = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    serveur.listen((requete) async {
      autorisationRecue = requete.headers.value(HttpHeaders.authorizationHeader);
      final texte = await utf8.decoder.bind(requete).join();
      corpsRecu = texte.isEmpty ? null : jsonDecode(texte) as Map<String, dynamic>;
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

  test('la connexion rend les deux jetons et envoie username et password', () async {
    corps = {'token': 'jeton-acces', 'refresh_token': 'jeton-renouvellement'};
    final jetons = await crm.connexion('kone@revendeur-abidjan.ci', 'secret-de-test');
    expect(jetons.acces, 'jeton-acces');
    expect(jetons.renouvellement, 'jeton-renouvellement');
    // Les noms de champs sont ceux du contrat, pas « identifiant » / « mot de passe ».
    expect(corpsRecu, {'username': 'kone@revendeur-abidjan.ci', 'password': 'secret-de-test'});
  });

  test('un 401 à la connexion devient une phrase pour le revendeur', () async {
    code = 401;
    corps = {'code': 401, 'message': 'Invalid credentials.'};
    // Le message anglais du serveur ne doit pas arriver sur le chantier.
    await expectLater(
      crm.connexion('kone@revendeur-abidjan.ci', 'mauvais'),
      throwsA(isA<ErreurCrm>().having((e) => '$e', 'message', 'Identifiant ou mot de passe incorrect.')),
    );
  });

  test('le compte est relu, et le jeton part dans l\'en-tête', () async {
    corps = {
      'identifiant': 'kone@revendeur-abidjan.ci',
      'nom': 'Ibrahim KONÉ',
      'role': 'revendeur',
      'actif': true,
      'revendeur': {'id': 'R3K9', 'nom': 'Agri-Services Bouaké', 'revoque': false},
    };
    final compte = await crm.compte('jeton-acces');
    expect(compte.nom, 'Ibrahim KONÉ');
    expect(compte.role, 'revendeur');
    expect(compte.revendeurId, 'R3K9');
    expect(compte.peutEmettre, isTrue);
    // Le jeton voyage dans Authorization : jamais dans l'URL, qui se trace.
    expect(autorisationRecue, 'Bearer jeton-acces');
  });

  test('un revendeur révoqué ou un compte désactivé ne peut pas émettre', () async {
    corps = {
      'identifiant': 'kone@revendeur-abidjan.ci',
      'nom': 'Ibrahim KONÉ',
      'role': 'revendeur',
      'actif': true,
      'revendeur': {'id': 'R3K9', 'nom': 'Agri-Services Bouaké', 'revoque': true},
    };
    expect((await crm.compte('jeton-acces')).peutEmettre, isFalse);
  });

  test('un 403 sur le compte dit pourquoi, en français', () async {
    code = 403;
    corps = {'title': 'An error occurred', 'detail': 'Access Denied.', 'status': 403};
    await expectLater(
      crm.compte('jeton-acces'),
      throwsA(isA<ErreurCrm>().having((e) => '$e', 'message', "Ce compte n'a pas le droit d'émettre des licences.")),
    );
  });

  test('le CRM injoignable se dit comme un problème de réseau', () async {
    // Un port fermé : c'est le cas du chantier sans réseau.
    final horsLigne = Crm(adresse: 'http://127.0.0.1:1');
    await expectLater(
      horsLigne.connexion('kone@revendeur-abidjan.ci', 'secret-de-test'),
      throwsA(isA<ErreurCrm>().having((e) => '$e', 'message', 'Le CRM est injoignable. Vérifiez le réseau.')),
    );
    horsLigne.fermer();
  });
}
