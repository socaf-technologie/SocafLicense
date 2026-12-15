import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:socaf_license/core/crm.dart';
import 'package:socaf_license/core/license_core.dart';

void main() {
  // LM2-1. Deux refus que le revendeur doit comprendre sans appeler personne :
  // son certificat est échu, ou son compte n'a plus le droit d'émettre.
  // Le serveur local rend les réponses d'exemple du contrat LB9-1.
  late HttpServer serveur;
  late Crm crm;
  late int code;
  late Object corps;
  Map<String, dynamic>? corpsRecu;
  String? cheminRecu;

  setUp(() async {
    code = 200;
    corps = {};
    serveur = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    serveur.listen((requete) async {
      cheminRecu = requete.uri.path;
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

  // ---- le certificat demandé au CRM -------------------------------------

  test('le certificat est demandé avec la clé publique, au chemin du contrat', () async {
    corps = {
      'certificat': 'Y29ycHM.c2ln',
      'revendeur': 'rev-abidjan',
      'nom': 'Revendeur Abidjan',
      'valideJusquau': '2027-06-30',
    };
    final recu = await crm.demanderCertificat('jeton-acces', 'bGEtY2xlLXB1YmxpcXVl');
    expect(cheminRecu, '/api/app/certificat');
    expect(corpsRecu, {'clePublique': 'bGEtY2xlLXB1YmxpcXVl'});
    expect(recu.certificat, 'Y29ycHM.c2ln');
    expect(recu.revendeurId, 'rev-abidjan');
    expect(recu.valideJusquau, DateTime.parse('2027-06-30'));
  });

  test('un certificat sans date limite est rendu sans date', () async {
    corps = {'certificat': 'Y29ycHM.c2ln', 'revendeur': 'r', 'nom': 'R', 'valideJusquau': null};
    expect((await crm.demanderCertificat('j', 'k')).valideJusquau, isNull);
  });

  test('un 403 est un refus définitif, pas une invitation à se reconnecter', () async {
    // Le contrat : « Compte désactivé, revendeur révoqué, ou compte sans rôle d'app ».
    code = 403;
    corps = {'detail': "Ce revendeur n'est plus autorisé à émettre des licences."};
    await expectLater(
      crm.demanderCertificat('jeton-acces', 'cle'),
      throwsA(isA<RefusDeDroits>().having((e) => e.message, 'message', contains('contactez le fournisseur'))),
    );
  });

  test('un 401 reste un refus ordinaire : la session a expiré', () async {
    code = 401;
    corps = {'code': 401, 'message': 'Invalid credentials.'};
    // Il ne doit surtout pas être définitif : se reconnecter suffit.
    await expectLater(
      crm.demanderCertificat('jeton-perime', 'cle'),
      throwsA(isA<ErreurCrm>().having((e) => e is RefusDeDroits, 'définitif', isFalse)),
    );
  });

  test('un 422 parle du téléphone, pas de l\'opérateur', () async {
    code = 422;
    corps = {'detail': 'Clé publique inutilisable : 32 octets en base64 attendus.'};
    await expectLater(
      crm.demanderCertificat('j', 'cle-abimee'),
      throwsA(isA<ErreurCrm>().having((e) => e.message, 'message', contains('Réinstallez'))),
    );
  });

  // ---- le certificat échu bloque l'émission, hors réseau -----------------

  group('certificat échu', () {
    /// Une identité de revendeur dont le certificat expire le jour dit.
    ResellerIdentity revendeurValableJusquau(String jour) {
      // Le certificat est un corps en base64url suivi de sa signature.
      final corpsCert = base64Url.encode(utf8.encode(jsonEncode({'id': 'rev1', 'until': jour}))).replaceAll('=', '');
      return ResellerIdentity(
        id: 'rev1',
        name: 'Revendeur Abidjan',
        seed: Uint8List.fromList(List<int>.filled(32, 3)),
        cert: '$corpsCert.c2ln',
      );
    }

    test('la date limite du certificat est bien relue', () {
      expect(revendeurValableJusquau('2027-06-30').validUntil, DateTime.parse('2027-06-30'));
    });

    test('un certificat échu bloque l\'émission avec une phrase claire', () async {
      final hier = DateTime.now().subtract(const Duration(days: 1));
      final revendeur = revendeurValableJusquau(
          '${hier.year}-${hier.month.toString().padLeft(2, '0')}-${hier.day.toString().padLeft(2, '0')}');
      await expectLater(
        issueLicense(revendeur,
            machine: 'A50CC-45153-37664-AE4FC',
            companyRef: 'C23456789A',
            companyName: 'Ets Kone',
            companyPhone: '0707070707',
            plan: 'pro'),
        throwsA(isA<LicenseException>()
            .having((e) => e.message, 'message', contains('a expiré le'))
            .having((e) => e.message, 'message', contains('contactez le fournisseur'))),
      );
    });

    test('un certificat valable aujourd\'hui laisse émettre', () async {
      final demain = DateTime.now().add(const Duration(days: 1));
      final revendeur = revendeurValableJusquau(
          '${demain.year}-${demain.month.toString().padLeft(2, '0')}-${demain.day.toString().padLeft(2, '0')}');
      final emise = await issueLicense(revendeur,
          machine: 'A50CC-45153-37664-AE4FC',
          companyRef: 'C23456789A',
          companyName: 'Ets Kone',
          companyPhone: '0707070707',
          plan: 'pro');
      expect(emise.key, startsWith('SW2.'));
    });
  });
}
