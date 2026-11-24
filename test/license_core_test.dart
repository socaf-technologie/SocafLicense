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
    final payload = vectors['payload'] as Map<String, dynamic>;
    final issued = await issueLicense(
      reseller,
      machine: payload['machine'] as String,
      customer: payload['customer'] as String,
      expires: null,
      today: DateTime.parse(payload['issued'] as String),
      id: payload['id'] as String,
    );
    expect(issued.key, vectors['licence']);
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
      () => issueLicense(reseller, machine: 'A50CC-45153-37664-AE4FC', customer: 'C',
          expires: DateTime(2020, 1, 1), today: DateTime(2026, 11, 6)),
      throwsA(isA<LicenseException>()),
    );
    expect(addYears(DateTime(2028, 2, 29), 1), DateTime(2029, 2, 28));
  });
}
