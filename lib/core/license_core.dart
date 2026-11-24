// Licence keys compatible with SOCAF WEIGH AGRI (see shared/licensing/token.py on the Windows side).
//
//   SW2.<body>.<sig>.<cert>.<certsig>
//   body = base64url(canonical JSON payload), signed text = "SW2.<body>" with the reseller's Ed25519 key,
//   cert/certsig = the reseller certificate signed by the vendor (kept as received at import).
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

class LicenseException implements Exception {
  LicenseException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Same output as Python's json.dumps(sort_keys=True, separators=(",", ":")) with ensure_ascii.
String canonicalJson(Map<String, Object?> map) {
  final keys = map.keys.toList()..sort();
  final out = StringBuffer('{');
  for (var i = 0; i < keys.length; i++) {
    if (i > 0) out.write(',');
    out
      ..write(_string(keys[i]))
      ..write(':')
      ..write(_value(map[keys[i]]));
  }
  return (out..write('}')).toString();
}

String _value(Object? v) {
  if (v == null) return 'null';
  if (v is String) return _string(v);
  if (v is bool || v is int) return v.toString();
  throw ArgumentError('Unsupported JSON value: $v');
}

String _string(String s) {
  final out = StringBuffer('"');
  for (final c in s.codeUnits) {
    switch (c) {
      case 0x22:
        out.write('\\"');
      case 0x5c:
        out.write('\\\\');
      case 0x0a:
        out.write('\\n');
      case 0x0d:
        out.write('\\r');
      case 0x09:
        out.write('\\t');
      case 0x08:
        out.write('\\b');
      case 0x0c:
        out.write('\\f');
      default:
        if (c < 0x20 || c > 0x7e) {
          out.write('\\u${c.toRadixString(16).padLeft(4, '0')}');
        } else {
          out.writeCharCode(c);
        }
    }
  }
  return (out..write('"')).toString();
}

String b64url(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

Uint8List unb64url(String text) =>
    Uint8List.fromList(base64Url.decode(text.padRight(text.length + (4 - text.length % 4) % 4, '=')));

final RegExp _machinePattern = RegExp(r'^[0-9A-F]{5}(-[0-9A-F]{5}){3}$');

/// Accepts the typed code or the content of the QR code of the Windows activation screen.
String? parseMachineCode(String raw) {
  var text = raw.trim().toUpperCase();
  if (text.startsWith('SOCAF-LIC:')) text = text.substring('SOCAF-LIC:'.length);
  text = text.replaceAll(RegExp(r'\s'), '');
  if (text.length == 20 && !text.contains('-')) {
    text = [for (var i = 0; i < 20; i += 5) text.substring(i, i + 5)].join('-');
  }
  return _machinePattern.hasMatch(text) ? text : null;
}

/// A reseller: private key (32-byte seed) and certificate received from the vendor.
class ResellerIdentity {
  ResellerIdentity({required this.id, required this.name, required this.seed, required this.cert});

  final String id;
  final String name;
  final Uint8List seed;
  final String cert; // "<cert>.<certsig>"

  /// Parses the file / QR code created by ``license_generator.py reseller-add``.
  factory ResellerIdentity.fromJson(String text) {
    try {
      final map = jsonDecode(text.trim()) as Map<String, dynamic>;
      final identity = ResellerIdentity(
        id: map['id'] as String,
        name: map['reseller'] as String,
        seed: Uint8List.fromList(base64.decode(map['seed'] as String)),
        cert: map['cert'] as String,
      );
      if (identity.seed.length != 32 || identity.cert.split('.').length != 2) throw const FormatException();
      return identity;
    } catch (_) {
      throw LicenseException('Fichier revendeur invalide.');
    }
  }

  Map<String, dynamic> toMap() => {'id': id, 'reseller': name, 'seed': base64.encode(seed), 'cert': cert};

  /// Last day the certificate lets this reseller issue licences (null = no limit).
  DateTime? get validUntil {
    final cert = jsonDecode(utf8.decode(unb64url(this.cert.split('.').first))) as Map<String, dynamic>;
    final until = cert['until'] as String?;
    return until == null ? null : DateTime.parse(until);
  }

  /// Checks that the private key matches the public key certified by the vendor.
  Future<void> verifyConsistency() async {
    final cert = jsonDecode(utf8.decode(unb64url(this.cert.split('.').first))) as Map<String, dynamic>;
    final pair = await Ed25519().newKeyPairFromSeed(seed);
    final pub = await pair.extractPublicKey();
    if (base64.encode(pub.bytes) != cert['pub']) throw LicenseException('La clé ne correspond pas au certificat.');
  }
}

class IssuedLicense {
  IssuedLicense({required this.key, required this.payload});
  final String key;
  final Map<String, Object?> payload;
}

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Same date as the generator's ``--years``: one year later (29 February -> 28 February).
DateTime addYears(DateTime day, int years) {
  final feb29 = day.month == 2 && day.day == 29;
  return DateTime(day.year + years, day.month, feb29 ? 28 : day.day);
}

Future<IssuedLicense> issueLicense(
  ResellerIdentity reseller, {
  required String machine,
  required String customer,
  DateTime? expires,
  DateTime? today,
  String? id,
}) async {
  final code = parseMachineCode(machine);
  if (code == null) throw LicenseException('Code machine invalide (4 groupes de 5 caractères).');
  final name = customer.trim();
  if (name.isEmpty) throw LicenseException('Saisissez le nom du client.');
  final now = today ?? DateTime.now();
  final until = reseller.validUntil;
  if (until != null && DateTime(now.year, now.month, now.day).isAfter(until)) {
    throw LicenseException('Votre certificat de revendeur a expiré le ${_day(until)} : contactez le fournisseur.');
  }
  if (expires != null && !expires.isAfter(DateTime(now.year, now.month, now.day))) {
    throw LicenseException("La date d'expiration doit être dans le futur.");
  }
  final random = Random.secure();
  final payload = <String, Object?>{
    'v': 1,
    'id': id ?? List.generate(12, (_) => random.nextInt(16).toRadixString(16)).join(),
    'product': 'SOCAF-WEIGH-AGRI',
    'customer': name,
    'machine': code,
    'issued': _day(now),
    'expires': expires == null ? null : _day(expires),
    'issuer': reseller.name,
  };
  final body = b64url(utf8.encode(canonicalJson(payload)));
  final algorithm = Ed25519();
  final pair = await algorithm.newKeyPairFromSeed(reseller.seed);
  final signature = await algorithm.sign(utf8.encode('SW2.$body'), keyPair: pair);
  return IssuedLicense(key: 'SW2.$body.${b64url(signature.bytes)}.${reseller.cert}', payload: payload);
}
