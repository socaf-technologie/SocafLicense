// Licence keys compatible with SOCAF WEIGH AGRI (see shared/licensing/token.py on the Windows side).
//
//   SW2.<body>.<sig>.<cert>.<certsig>
//   body = base64url(canonical JSON payload), signed text = "SW2.<body>" with the reseller's Ed25519 key,
//   cert/certsig = the reseller certificate signed by the vendor (kept as received at import).
//
// Payload: the single format of socafweigh-contracts, contracts/socafweigh/03-formats-json.md, section 1
// (v, id, product, plan, company {ref, name, contact1}, machine, issued, expires).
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
  if (v is Map<String, Object?>) return canonicalJson(v); // nested object (company): keys sorted too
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

/// Formulas of the contract (field "plan"). "basic" is the former name of "local".
const List<String> plans = ['local', 'pro', 'cloud', 'enterprise'];

/// Labels shown in the form.
const Map<String, String> planLabels = {'local': 'Local', 'pro': 'Pro', 'cloud': 'Cloud', 'enterprise': 'Enterprise'};

/// Characters of a company reference: no 0/O, 1/I/L (read on a phone or typed without mistakes).
const String refAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
final RegExp _refPattern = RegExp('^C[$refAlphabet]{9}\$');

/// Company reference typed by the reseller (spaces and case ignored), or null when invalid.
String? parseCompanyRef(String raw) {
  final text = raw.replaceAll(RegExp(r'\s'), '').toUpperCase();
  return _refPattern.hasMatch(text) ? text : null;
}

/// New company reference: "C" + 9 characters. It never changes afterwards (key of the company on the server).
String newCompanyRef([Random? random]) {
  final r = random ?? Random.secure();
  return 'C${List.generate(9, (_) => refAlphabet[r.nextInt(refAlphabet.length)]).join()}';
}

/// Ivorian phone number: 10 digits, without +225 nor spaces; null when invalid.
String? parsePhone(String raw) {
  var text = raw.replaceAll(RegExp(r'[\s.\-]'), '');
  if (text.startsWith('+225')) text = text.substring(4);
  if (text.startsWith('00225')) text = text.substring(5);
  return RegExp(r'^\d{10}$').hasMatch(text) ? text : null;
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

/// Signs [payload] with the reseller's key: `SW2.<body>.<sig>.<cert>.<certsig>`.
Future<String> signAsReseller(ResellerIdentity reseller, Map<String, Object?> payload) async {
  final body = b64url(utf8.encode(canonicalJson(payload)));
  final algorithm = Ed25519();
  final pair = await algorithm.newKeyPairFromSeed(reseller.seed);
  final signature = await algorithm.sign(utf8.encode('SW2.$body'), keyPair: pair);
  return 'SW2.$body.${b64url(signature.bytes)}.${reseller.cert}';
}

/// Relit la charge utile d'une clé SW2 **sans vérifier sa signature**.
///
/// LM2-2. Réservé aux clés que ce téléphone a lui-même émises et gardées : on
/// y relit ce que l'historique n'avait pas enregistré. Pour une clé reçue
/// d'ailleurs, c'est [verifyResellerLicense] qu'il faut appeler, car seule la
/// signature dit si la clé est authentique.
Map<String, dynamic>? chargeUtileSansControle(String cle) {
  try {
    final parties = cle.replaceAll(RegExp(r'\s'), '').split('.');
    // Une clé SW2 compte cinq parties ; la deuxième porte la charge utile.
    if (parties.length != 5 || parties[0] != 'SW2') return null;
    return jsonDecode(utf8.decode(unb64url(parties[1]))) as Map<String, dynamic>;
  } catch (_) {
    // Une clé abîmée ne doit pas faire tomber l'écran d'historique.
    return null;
  }
}

/// Checks an SW2 key as the Windows application does (token.py, verify): certificate signed by the vendor's
/// root key, licence signed by the certified reseller key. Returns the payload; throws [LicenseException].
Future<Map<String, dynamic>> verifyResellerLicense(String key, List<int> rootPublicKey) async {
  final parts = key.replaceAll(RegExp(r'\s'), '').split('.');
  if (parts.length != 5 || parts[0] != 'SW2') throw LicenseException('Clé de licence invalide.');
  final algorithm = Ed25519();
  Future<void> check(List<int> pub, String sig, String text) async {
    final ok = await algorithm.verify(utf8.encode(text),
        signature: Signature(unb64url(sig), publicKey: SimplePublicKey(pub, type: KeyPairType.ed25519)));
    if (!ok) throw LicenseException('Clé de licence invalide (signature incorrecte).');
  }

  await check(rootPublicKey, parts[4], 'CERT.${parts[3]}');
  final cert = jsonDecode(utf8.decode(unb64url(parts[3]))) as Map<String, dynamic>;
  await check(base64.decode(cert['pub'] as String), parts[2], 'SW2.${parts[1]}');
  return jsonDecode(utf8.decode(unb64url(parts[1]))) as Map<String, dynamic>;
}

Future<IssuedLicense> issueLicense(
  ResellerIdentity reseller, {
  required String machine,
  required String companyRef,
  required String companyName,
  required String companyPhone,
  required String plan,
  DateTime? expires,
  DateTime? today,
  String? id,
}) async {
  final code = parseMachineCode(machine);
  if (code == null) throw LicenseException('Code machine invalide (4 groupes de 5 caractères).');
  final ref = parseCompanyRef(companyRef);
  if (ref == null) throw LicenseException("Référence de l'entreprise invalide : C suivi de 9 caractères (sans 0, O, 1, I, L).");
  final name = companyName.trim();
  if (name.isEmpty) throw LicenseException("Saisissez le nom de l'entreprise.");
  final phone = parsePhone(companyPhone);
  if (phone == null) throw LicenseException("Téléphone de l'entreprise invalide : 10 chiffres, sans +225.");
  if (!plans.contains(plan)) throw LicenseException('Choisissez la formule.');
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
    'plan': plan,
    'company': <String, Object?>{'ref': ref, 'name': name, 'contact1': phone},
    'machine': code,
    'issued': _day(now),
    'expires': expires == null ? null : _day(expires),
  };
  return IssuedLicense(key: await signAsReseller(reseller, payload), payload: payload);
}
