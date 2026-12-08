import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:socaf_license/core/license_core.dart';

void main() {
  // test/vectors/license_vectors.json is written by the Python test-suite of SocafWeigh (fixed keys):
  // the exact same key must come out of this implementation, otherwise the Windows application would refuse it.
  final vectors = jsonDecode(File('test/vectors/license_vectors.json').readAsStringSync()) as Map<String, dynamic>;

  test('reproduces the key signed by the Python reference byte for byte', () async {
    final reseller = ResellerIdentity(
      id: 'vec00001',
      name: 'Revendeur Test',
      seed: base64.decode(vectors['reseller_seed'] as String),
      cert: vectors['cert'] as String,
    );
    await reseller.verifyConsistency();
    final payload = (vectors['payload'] as Map<String, dynamic>).cast<String, Object?>();
    expect(await signAsReseller(reseller, payload), vectors['licence']);
  });

  test('canonical JSON escapes like Python (ensure_ascii, sorted keys)', () {
    final bs = String.fromCharCode(92); // a backslash
    final e = String.fromCharCode(0xe9), eUp = String.fromCharCode(0xc9);
    expect(canonicalJson({'b': 1, 'a': 'Soci${e}t$e "$eUp"\n', 'c': null}),
        '{"a":"Soci${bs}u00e9t${bs}u00e9 $bs"${bs}u00c9$bs"${bs}n","b":1,"c":null}');
  });

  test('machine code: typed, pasted or scanned', () {
    expect(parseMachineCode('a50cc-45153-37664-ae4fc'), 'A50CC-45153-37664-AE4FC');
    expect(parseMachineCode('SOCAF-LIC:A50CC-45153-37664-AE4FC'), 'A50CC-45153-37664-AE4FC');
    expect(parseMachineCode('A50CC4515337664AE4FC'), 'A50CC-45153-37664-AE4FC');
    expect(parseMachineCode('A50CC-45153'), isNull);
    expect(parseMachineCode('ZZZZZ-45153-37664-AE4FC'), isNull);
  });

  test('refuses an expired reseller certificate and a past expiry', () async {
    final reseller = ResellerIdentity(
      id: 'x', name: 'R', seed: base64.decode(vectors['reseller_seed'] as String), cert: vectors['cert'] as String);
    expect(
      () => issueLicense(reseller, machine: 'A50CC-45153-37664-AE4FC', companyRef: 'CD3J89VWMP', companyName: 'C',
          companyPhone: '0708091011', plan: 'pro', expires: DateTime(2020, 1, 1), today: DateTime(2026, 11, 6)),
      throwsA(isA<LicenseException>()),
    );
    expect(addYears(DateTime(2028, 2, 29), 1), DateTime(2029, 2, 28));
  });

  // L11 : format unique de la licence (socafweigh-contracts, 03-formats-json.md, section 1).
  group('format unique (L11)', () {
    ResellerIdentity vendeur() => ResellerIdentity(
        id: 'vec00001', name: 'Revendeur Test', seed: base64.decode(vectors['reseller_seed'] as String), cert: vectors['cert'] as String);
    Future<IssuedLicense> emettre({String plan = 'pro', String ref = 'CD3J89VWMP', String phone = '0708091011'}) => issueLicense(
        vendeur(), machine: 'A50CC-45153-37664-AE4FC', companyRef: ref, companyName: 'Coopérative de Daloa',
        companyPhone: phone, plan: plan, today: DateTime(2026, 12, 8), id: 'vec000000002');

    test('la licence porte le produit, la formule et l\'entreprise ; JSON identique à Python', () async {
      final issued = await emettre();
      final bs = String.fromCharCode(92);
      // Sortie de Python : json.dumps(payload, sort_keys=True, separators=(",", ":")), comme token.py.
      const attendu = '{"company":{"contact1":"0708091011","name":"Coop@u00e9rative de Daloa","ref":"CD3J89VWMP"},'
          '"expires":null,"id":"vec000000002","issued":"2026-12-08","machine":"A50CC-45153-37664-AE4FC",'
          '"plan":"pro","product":"SOCAF-WEIGH-AGRI","v":1}';
      expect(canonicalJson(issued.payload), attendu.replaceAll('@', bs));
      expect(issued.key.split('.'), hasLength(5));
      expect(issued.key, startsWith('SW2.'));
    });

    test('la signature est vérifiée comme le fait le Desktop (certificat racine puis revendeur)', () async {
      final issued = await emettre(plan: 'enterprise');
      final racine = base64.decode(vectors['root_public'] as String);
      final lu = await verifyResellerLicense(issued.key, racine);
      expect(lu['plan'], 'enterprise');
      expect(lu['product'], 'SOCAF-WEIGH-AGRI');
      expect(lu['company'], {'contact1': '0708091011', 'name': 'Coopérative de Daloa', 'ref': 'CD3J89VWMP'});
      // Une seule lettre changée dans le contenu : signature refusée.
      final parts = issued.key.split('.');
      final altere = [parts[0], parts[1].replaceFirst(parts[1][10], parts[1][10] == 'A' ? 'B' : 'A'), ...parts.skip(2)].join('.');
      expect(() => verifyResellerLicense(altere, racine), throwsA(isA<LicenseException>()));
    });

    test('les quatre formules sont émises ; une autre est refusée', () async {
      for (final plan in plans) {
        expect((await emettre(plan: plan)).payload['plan'], plan);
      }
      expect(() => emettre(plan: 'basic'), throwsA(isA<LicenseException>()));
    });

    test('référence et téléphone de l\'entreprise contrôlés', () async {
      expect(parseCompanyRef(' cd3j 89vwmp '), 'CD3J89VWMP');
      expect(parseCompanyRef('CD3J89VWM0'), isNull); // 0 interdit
      expect(parseCompanyRef('XD3J89VWMP'), isNull); // doit commencer par C
      final ref = newCompanyRef();
      expect(parseCompanyRef(ref), ref);
      expect(parsePhone('+225 07 08 09 10 11'), '0708091011');
      expect(parsePhone('0708'), isNull);
      expect(() => emettre(ref: 'C123'), throwsA(isA<LicenseException>()));
      expect(() => emettre(phone: '12'), throwsA(isA<LicenseException>()));
    });
  });
}
