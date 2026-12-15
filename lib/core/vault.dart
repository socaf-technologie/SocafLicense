// Secure storage: reseller key (Android Keystore-backed), PIN (salted PBKDF2), history of issued licences.
// LM1-1 : s'y ajoute la clé que le téléphone crée lui-même (voir cle_appareil.dart).
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'cle_appareil.dart';
import 'crm.dart';
import 'license_core.dart';

class HistoryEntry {
  HistoryEntry(
      {required this.date,
      required this.customer,
      required this.machine,
      required this.expires,
      required this.key,
      this.plan,
      this.transmise = false});

  final String date;
  final String customer;
  final String machine;
  final String? expires; // null = perpetual
  final String key;

  /// LM2-2. La formule vendue : Local, Pro, Cloud ou Enterprise.
  ///
  /// Nulle pour les licences émises avant LM2-2 ; elle se retrouve alors dans
  /// la clé, que l'historique garde entière (voir [formule]).
  final String? plan;

  /// LM1-4. Vrai une fois la licence enregistrée au registre du CRM.
  ///
  /// Fausse par défaut : une licence émise hors réseau attend son tour, et
  /// les historiques déjà présents sur les téléphones sont relus « à envoyer ».
  final bool transmise;

  Map<String, dynamic> toMap() => {
        'date': date,
        'customer': customer,
        'machine': machine,
        'expires': expires,
        'key': key,
        'plan': plan,
        'transmise': transmise,
      };

  factory HistoryEntry.fromMap(Map<String, dynamic> m) => HistoryEntry(
      date: m['date'] as String,
      customer: m['customer'] as String,
      machine: m['machine'] as String,
      expires: m['expires'] as String?,
      key: m['key'] as String,
      plan: m['plan'] as String?,
      // Champ absent des anciennes entrées : elles restent donc à envoyer.
      transmise: m['transmise'] == true);

  /// La même entrée, marquée transmise.
  HistoryEntry get marquee => HistoryEntry(
      date: date,
      customer: customer,
      machine: machine,
      expires: expires,
      key: key,
      plan: plan,
      transmise: true);

  /// La formule à montrer, retrouvée dans la clé si elle n'a pas été enregistrée.
  ///
  /// LM2-2. Les téléphones déjà en service ont un historique sans formule :
  /// plutôt que de leur laisser une colonne vide, on la relit dans la clé, qui
  /// la porte depuis le premier jour.
  String get formule =>
      plan ?? chargeUtileSansControle(key)?['plan'] as String? ?? 'formule inconnue';
}

class PinLockedException implements Exception {
  PinLockedException(this.until);
  final DateTime until;
}

class Vault {
  Vault([FlutterSecureStorage? storage]) : _s = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _s;
  static const _maxFails = 5;
  static final _kdf = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: 100000, bits: 256);

  // -- reseller identity --------------------------------------------------------------
  Future<ResellerIdentity?> loadIdentity() async {
    final text = await _s.read(key: 'identity');
    return text == null ? null : ResellerIdentity.fromJson(text);
  }

  Future<void> saveIdentity(ResellerIdentity identity) =>
      _s.write(key: 'identity', value: jsonEncode(identity.toMap()));

  // -- clé du téléphone (LM1-1) -------------------------------------------------------
  /// La clé créée par ce téléphone, ou `null` tant qu'elle n'existe pas.
  Future<CleAppareil?> chargerCleAppareil() async {
    // Le coffre ne rend que du texte : la graine y est rangée en base64.
    final texte = await _s.read(key: 'cle_appareil');
    if (texte == null) return null;
    return CleAppareil(Uint8List.fromList(base64.decode(texte)));
  }

  /// Rend la clé du téléphone, en la créant si c'est la première ouverture.
  ///
  /// La graine est écrite une seule fois : une clé nouvelle à chaque démarrage
  /// invaliderait le certificat déjà délivré par le CRM.
  Future<CleAppareil> cleAppareil() async {
    final existante = await chargerCleAppareil();
    if (existante != null) return existante;
    final neuve = await CleAppareil.creer();
    // Écriture dans le coffre adossé au Keystore : la graine ne sort pas d'ici.
    await _s.write(key: 'cle_appareil', value: base64.encode(neuve.graine));
    return neuve;
  }

  // -- session du CRM (LM1-2) ---------------------------------------------------------
  /// La session ouverte : les jetons et le compte, ou `null` si personne n'est connecté.
  ///
  /// Elle est gardée dans le coffre pour que l'app s'ouvre hors réseau : sur un
  /// chantier, on ne peut pas rappeler le CRM à chaque démarrage.
  Future<({Jetons jetons, CompteApp compte})?> chargerSession() async {
    final texte = await _s.read(key: 'session');
    if (texte == null) return null;
    final map = jsonDecode(texte) as Map<String, dynamic>;
    return (
      jetons: Jetons.deJson(map['jetons'] as Map<String, dynamic>),
      compte: CompteApp.deJson(map['compte'] as Map<String, dynamic>),
    );
  }

  /// Écrit la session après une connexion réussie.
  Future<void> enregistrerSession(Jetons jetons, CompteApp compte) => _s.write(
        key: 'session',
        value: jsonEncode({'jetons': jetons.versMap(), 'compte': compte.versMap()}),
      );

  /// Efface la session seule : la clé du téléphone et l'historique restent.
  Future<void> oublierSession() => _s.delete(key: 'session');

  // -- PIN ----------------------------------------------------------------------------
  Future<bool> hasPin() async => await _s.read(key: 'pin_hash') != null;

  Future<List<int>> _hash(String pin, List<int> salt) async =>
      (await _kdf.deriveKeyFromPassword(password: pin, nonce: salt)).extractBytes();

  Future<void> setPin(String pin) async {
    final salt = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    await _s.write(key: 'pin_salt', value: base64.encode(salt));
    await _s.write(key: 'pin_hash', value: base64.encode(await _hash(pin, salt)));
    await _s.write(key: 'pin_fails', value: '0');
  }

  /// True when the PIN is right. After 5 wrong PINs the app locks for a growing delay.
  Future<bool> checkPin(String pin) async {
    final until = int.tryParse(await _s.read(key: 'pin_lock_until') ?? '') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (until > now) throw PinLockedException(DateTime.fromMillisecondsSinceEpoch(until));
    final salt = base64.decode(await _s.read(key: 'pin_salt') ?? '');
    final stored = await _s.read(key: 'pin_hash');
    final ok = stored != null && base64.encode(await _hash(pin, salt)) == stored;
    var fails = int.tryParse(await _s.read(key: 'pin_fails') ?? '') ?? 0;
    if (ok) {
      await _s.write(key: 'pin_fails', value: '0');
      return true;
    }
    fails += 1;
    await _s.write(key: 'pin_fails', value: '$fails');
    if (fails >= _maxFails) {
      final seconds = 30 * pow(2, min(fails - _maxFails, 6)).toInt();
      await _s.write(key: 'pin_lock_until', value: '${now + seconds * 1000}');
    }
    return false;
  }

  Future<bool> biometricEnabled() async => await _s.read(key: 'biometric') == '1';
  Future<void> setBiometric(bool on) => _s.write(key: 'biometric', value: on ? '1' : '0');

  // -- history ------------------------------------------------------------------------
  Future<List<HistoryEntry>> history() async {
    final text = await _s.read(key: 'history');
    if (text == null) return [];
    return [for (final m in jsonDecode(text) as List) HistoryEntry.fromMap(m as Map<String, dynamic>)];
  }

  Future<void> addHistory(HistoryEntry entry) async {
    final all = await history();
    await _s.write(key: 'history', value: jsonEncode([entry, ...all].map((e) => e.toMap()).toList()));
  }

  /// Les licences qui n'ont pas encore atteint le registre du CRM (LM1-4).
  Future<List<HistoryEntry>> aEnvoyer() async =>
      (await history()).where((e) => !e.transmise).toList();

  /// Marque transmise la licence dont la clé est [cle].
  ///
  /// On réécrit tout l'historique : il tient dans un téléphone, et le coffre
  /// ne sait pas modifier une entrée au milieu.
  Future<void> marquerTransmise(String cle) async {
    final tout = await history();
    final majs = [for (final e in tout) e.key == cle ? e.marquee : e];
    await _s.write(key: 'history', value: jsonEncode(majs.map((e) => e.toMap()).toList()));
  }

  /// Removes everything (key, PIN, history).
  Future<void> wipe() => _s.deleteAll();
}
