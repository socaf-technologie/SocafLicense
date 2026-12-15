import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socaf_license/core/certificat.dart';
import 'package:socaf_license/core/cle_appareil.dart';
import 'package:socaf_license/core/crm.dart';
import 'package:socaf_license/core/license_core.dart';
import 'package:socaf_license/core/vault.dart';

/// Un coffre en mémoire : les tests n'ont ni Keystore ni téléphone.
class VaultEnMemoire implements Vault {
  VaultEnMemoire(this.cle);
  final CleAppareil cle;
  ResellerIdentity? identiteRangee;

  @override
  Future<CleAppareil> cleAppareil() async => cle;

  @override
  Future<void> saveIdentity(ResellerIdentity identity) async => identiteRangee = identity;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  // LM1-3. À la connexion, l'app envoie sa clé publique, reçoit son certificat,
  // le vérifie et le range ; il se renouvelle à chaque reconnexion.
  late HttpServer serveur;
  late Crm crm;
  late CleAppareil cle;
  late VaultEnMemoire vault;
  late int code;
  late Object corps;
  Map<String, dynamic>? corpsRecu;
  int appels = 0;

  /// Fabrique un certificat tel que le CRM le rend : le corps porte la clé
  /// publique certifiée, en base64, sous le nom « pub ».
  String certificatPour(String clePubliqueB64, {String? jusquau}) {
    final corpsCert = base64Url
        .encode(utf8.encode(jsonEncode({'id': 'rev-abidjan', 'pub': clePubliqueB64, 'until': jusquau})))
        .replaceAll('=', '');
    return '$corpsCert.c2lnbmF0dXJl';
  }

  setUp(() async {
    appels = 0;
    code = 200;
    corps = {};
    cle = await CleAppareil.creer();
    vault = VaultEnMemoire(cle);
    serveur = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    serveur.listen((requete) async {
      appels++;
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

  test('le téléphone envoie sa clé publique, et elle seule', () async {
    final publique = await cle.clePubliqueB64();
    corps = {'certificat': certificatPour(publique), 'revendeur': 'rev-abidjan', 'nom': 'Abidjan', 'valideJusquau': null};
    await recevoirCertificat(crm, vault, 'jeton-acces');
    expect(corpsRecu, {'clePublique': publique});
    // La graine privée ne doit apparaître nulle part dans ce qui est envoyé.
    expect(jsonEncode(corpsRecu), isNot(contains(base64.encode(cle.graine))));
  });

  test('le certificat reçu est rangé avec le nom et l\'identifiant du revendeur', () async {
    final publique = await cle.clePubliqueB64();
    corps = {
      'certificat': certificatPour(publique, jusquau: '2027-06-30'),
      'revendeur': 'rev-abidjan',
      'nom': 'Revendeur Abidjan',
      'valideJusquau': '2027-06-30',
    };
    final identite = await recevoirCertificat(crm, vault, 'jeton-acces');
    expect(vault.identiteRangee, isNotNull);
    expect(identite.id, 'rev-abidjan');
    expect(identite.name, 'Revendeur Abidjan');
    expect(identite.validUntil, DateTime.parse('2027-06-30'));
    // La clé rangée est bien celle du téléphone : l'émission pourra signer.
    expect(identite.seed, cle.graine);
  });

  test('un certificat qui ne correspond pas à la clé du téléphone est refusé', () async {
    // Le CRM certifie la clé d'un AUTRE téléphone : le certificat ne vaut rien
    // ici, et il faut s'en apercevoir à la connexion, pas à l'émission.
    final autre = await CleAppareil.creer();
    corps = {
      'certificat': certificatPour(await autre.clePubliqueB64()),
      'revendeur': 'rev-abidjan',
      'nom': 'Abidjan',
      'valideJusquau': null,
    };
    await expectLater(
      recevoirCertificat(crm, vault, 'jeton-acces'),
      throwsA(isA<LicenseException>().having((e) => e.message, 'message', contains('ne correspond pas'))),
    );
    // Rien ne doit être rangé : mieux vaut pas de certificat qu'un faux.
    expect(vault.identiteRangee, isNull);
  });

  test('se reconnecter renouvelle le certificat pour la même clé', () async {
    final publique = await cle.clePubliqueB64();
    corps = {'certificat': certificatPour(publique, jusquau: '2027-01-31'), 'revendeur': 'r', 'nom': 'R', 'valideJusquau': '2027-01-31'};
    final premier = await recevoirCertificat(crm, vault, 'jeton-acces');

    corps = {'certificat': certificatPour(publique, jusquau: '2027-06-30'), 'revendeur': 'r', 'nom': 'R', 'valideJusquau': '2027-06-30'};
    final second = await recevoirCertificat(crm, vault, 'jeton-acces');

    expect(appels, 2);
    // Le certificat change, la clé ne change pas : c'est tout l'enjeu.
    expect(second.cert, isNot(premier.cert));
    expect(second.seed, premier.seed);
    expect(second.validUntil, DateTime.parse('2027-06-30'));
  });

  test('un refus définitif ne range rien', () async {
    code = 403;
    corps = {'detail': "Ce revendeur n'est plus autorisé à émettre des licences."};
    await expectLater(recevoirCertificat(crm, vault, 'jeton-acces'), throwsA(isA<RefusDeDroits>()));
    expect(vault.identiteRangee, isNull);
  });

  test('la signature faite avec la clé reçue se vérifie avec la clé certifiée', () async {
    // Le bout qui compte vraiment : la clé rangée sait signer.
    final publique = await cle.clePubliqueB64();
    corps = {'certificat': certificatPour(publique), 'revendeur': 'r', 'nom': 'R', 'valideJusquau': null};
    final identite = await recevoirCertificat(crm, vault, 'jeton-acces');
    final paire = await Ed25519().newKeyPairFromSeed(identite.seed);
    final message = utf8.encode('essai');
    final signature = await Ed25519().sign(message, keyPair: paire);
    expect(await Ed25519().verify(message, signature: signature), isTrue);
  });
}
