// Le CRM vu par l'app : connexion d'un revendeur ou d'un technicien, puis son compte.
//
// LM1-2. Aucune bibliothèque HTTP n'est déclarée dans pubspec.yaml et la règle
// R15 interdit d'en ajouter une sans accord écrit : on s'en tient à HttpClient
// de dart:io, qui fait partie du langage.
import 'dart:convert';
import 'dart:io';

/// L'adresse du CRM. Elle n'est branchée pour de bon qu'en LM1-5.
const String adresseCrmParDefaut = 'https://gestionbackend.socaftechnologies.com';

/// Une erreur du CRM, telle qu'on la montre à l'opérateur : une phrase
/// française, pas un code. C'est un revendeur sur un chantier qui la lit.
class ErreurCrm implements Exception {
  /// [message] : la phrase montrée telle quelle à l'opérateur. [reseau] est
  /// vrai quand le CRM n'a pas pu être joint : ce n'est pas un refus, et la
  /// file d'attente doit rester entière (LM1-4).
  ErreurCrm(this.message, {this.reseau = false});
  final String message;

  /// Vrai quand le CRM était injoignable.
  final bool reseau;

  @override
  String toString() => message; // Sans préfixe : c'est l'opérateur qui lit.
}

/// Un refus que l'opérateur ne peut pas lever en réessayant (LM2-1).
///
/// Compte désactivé, revendeur révoqué, compte sans rôle d'app : réessayer ou
/// se reconnecter n'y changera rien. L'app doit le dire et s'arrêter là, au
/// lieu de renvoyer l'opérateur vers un écran de connexion qui ne servira pas.
class RefusDeDroits extends ErreurCrm {
  RefusDeDroits(super.message);
}

/// Une session que le CRM ne reconnaît plus : son jeton d'accès a vécu (LM2-6).
///
/// Elle se distingue d'un [ErreurCrm] ordinaire parce qu'elle se répare sans
/// personne : le jeton de renouvellement en obtient un neuf. Elle se distingue
/// d'un [RefusDeDroits] parce que le compte, lui, a toujours ses droits. Quand
/// le renouvellement lui-même se fait refuser, c'est la session entière qui est
/// perdue, et il faut alors redemander la connexion.
class SessionExpiree extends ErreurCrm {
  SessionExpiree(super.message);
}

/// Le certificat que le CRM délivre au téléphone (LM2-1, contrat LB9-1).
class CertificatApp {
  CertificatApp({
    required this.certificat,
    required this.revendeurId,
    required this.nom,
    required this.valideJusquau,
  });

  factory CertificatApp.deJson(Map<String, dynamic> j) => CertificatApp(
        certificat: j['certificat'] as String,
        revendeurId: j['revendeur'] as String,
        nom: j['nom'] as String,
        // Nul = sans date limite, comme pour le certificat déjà en place.
        valideJusquau: j['valideJusquau'] == null ? null : DateTime.parse(j['valideJusquau'] as String),
      );

  /// Le certificat lui-même, à coller dans les clés SW2.
  final String certificat;
  final String revendeurId;
  final String nom;

  /// Dernier jour où ce certificat autorise à émettre ; nul = sans limite.
  final DateTime? valideJusquau;
}

/// Les deux jetons rendus par `POST /api/login_check`.
class Jetons {
  /// [acces] : le JWT, valable une heure. [renouvellement] : le jeton long.
  Jetons({required this.acces, required this.renouvellement});

  /// [acces] se pose dans l'en-tête Authorization ; [renouvellement] évite de
  /// redemander le mot de passe.
  final String acces;
  final String renouvellement;

  /// Relit le couple rendu par le CRM.
  factory Jetons.deJson(Map<String, dynamic> map) {
    final acces = map['token'], renouvellement = map['refresh_token'];
    // Le contrat déclare les deux obligatoires : sans eux, rien n'est utilisable.
    if (acces is! String || renouvellement is! String) throw ErreurCrm('Réponse du CRM inattendue à la connexion.');
    return Jetons(acces: acces, renouvellement: renouvellement);
  }

  /// Pour le coffre.
  Map<String, Object?> versMap() => {'token': acces, 'refresh_token': renouvellement};
}

/// Le compte connecté, tel que `GET /api/app/compte` le décrit.
///
/// Les champs suivent le schéma CompteApp du contrat : [identifiant] est
/// l'adresse électronique, [nom] la personne, [role] « revendeur » ou
/// « technicien », [actif] faux si le compte a été désactivé, et le revendeur
/// de rattachement est décrit par [revendeurId], [revendeurNom] et
/// [revendeurRevoque] (« SOCAF interne » pour un technicien).
class CompteApp {
  /// Construit un compte à partir des champs du contrat.
  CompteApp({
    required this.identifiant,
    required this.nom,
    required this.role,
    required this.actif,
    required this.revendeurId,
    required this.revendeurNom,
    required this.revendeurRevoque,
  });

  /// Voir la documentation de la classe pour le sens de chaque champ.
  final String identifiant;
  final String nom;
  final String role;
  final bool actif;
  final String revendeurId;
  final String revendeurNom;
  final bool revendeurRevoque;

  /// Relit la réponse du CRM.
  factory CompteApp.deJson(Map<String, dynamic> map) {
    final revendeur = map['revendeur']; // Absent, on ne peut rien émettre.
    if (revendeur is! Map) throw ErreurCrm('Réponse du CRM inattendue : compte sans revendeur.');
    return CompteApp(
      identifiant: '${map['identifiant']}',
      nom: '${map['nom']}',
      role: '${map['role']}',
      actif: map['actif'] == true,
      revendeurId: '${revendeur['id']}',
      revendeurNom: '${revendeur['nom']}',
      revendeurRevoque: revendeur['revoque'] == true,
    );
  }

  /// Pour le coffre.
  Map<String, Object?> versMap() => {
        'identifiant': identifiant, 'nom': nom, 'role': role, 'actif': actif,
        'revendeur': {'id': revendeurId, 'nom': revendeurNom, 'revoque': revendeurRevoque},
      };

  /// Vrai quand ce compte a le droit d'émettre aujourd'hui.
  ///
  /// Le CRM refusera de toute façon le certificat (LM1-3) ; on le dit ici pour
  /// que l'app l'explique avant, au lieu d'un refus sec sur le chantier.
  bool get peutEmettre => actif && !revendeurRevoque;
}

/// Les appels de l'app au CRM.
class Crm {
  /// [adresse] : la racine du CRM. [client] : remplaçable pour les tests.
  Crm({String? adresse, HttpClient? client})
      : racine = Uri.parse(adresse ?? adresseCrmParDefaut),
        _client = client ?? HttpClient();

  /// La racine des URL appelées.
  final Uri racine;
  final HttpClient _client;

  /// Se connecte avec un compte du CRM et rend ses jetons.
  ///
  /// Le mot de passe ne sert qu'ici : seuls les jetons sont gardés ensuite.
  Future<Jetons> connexion(String identifiant, String motDePasse) async {
    final reponse = await _appel(
      'POST',
      '/api/login_check',
      corps: {'username': identifiant, 'password': motDePasse},
      refus: {401: 'Identifiant ou mot de passe incorrect.'},
    );
    return Jetons.deJson(reponse);
  }

  /// Rend un couple de jetons neuf sans redemander le mot de passe (LM2-6).
  ///
  /// Contrat `licences-admin` 1.0.0, `POST /api/token/refresh` : la route ne
  /// demande pas d'en-tête `Authorization`, seulement le jeton long dans le
  /// corps. Un 401 veut dire que ce jeton long est lui aussi mort, et c'est
  /// la seule situation où il faut vraiment redemander la connexion.
  Future<Jetons> renouveler(String jetonRenouvellement) async {
    final reponse = await _appel(
      'POST',
      '/api/token/refresh',
      corps: {'refresh_token': jetonRenouvellement},
      refus: {401: 'La session a expiré. Reconnectez-vous.'},
      expirees: const {401},
    );
    return Jetons.deJson(reponse);
  }

  /// Dit à qui appartient le jeton et sous quel revendeur il émet.
  Future<CompteApp> compte(String jetonAcces) async {
    final reponse = await _appel(
      'GET',
      '/api/app/compte',
      jeton: jetonAcces,
      refus: {
        401: 'La session a expiré. Reconnectez-vous.',
        // 403 : ni ROLE_REVENDEUR ni ROLE_TECHNICIEN, ou compte désactivé.
        403: "Ce compte n'a pas le droit d'émettre des licences.",
      },
    );
    return CompteApp.deJson(reponse);
  }

  /// Envoie au registre une licence émise sur le téléphone.
  ///
  /// Le contrat rend **200** quand la licence était déjà connue et **201**
  /// quand elle vient d'être écrite : les deux sont un succès, et c'est ce qui
  /// permet de rejouer la file sans créer de doublon.
  Future<void> envoyerLicence(String jetonAcces, String cle) async {
    await _appel(
      'POST',
      '/api/app/licences',
      jeton: jetonAcces,
      corps: {'cle': cle},
      refus: {
        401: 'La session a expiré. Reconnectez-vous.',
        403: "Ce compte n'a pas le droit d'envoyer des licences.",
      },
      // 422 : le motif exact vient du serveur, mot pour mot celui du contrôle.
      motifDuServeur: {422},
      // LM2-6 : un 401 ici n'est pas un refus de la licence mais du jeton.
      expirees: const {401},
    );
  }

  /// Demande au CRM un certificat pour la clé publique de ce téléphone.
  ///
  /// LM2-1 n'en garde que les refus : c'est LM1-3 qui rangera le certificat
  /// reçu. Un 403 est définitif — compte désactivé ou revendeur révoqué — et
  /// se distingue d'un 401, qui demande seulement de se reconnecter.
  Future<CertificatApp> demanderCertificat(String jetonAcces, String clePubliqueB64) async {
    final reponse = await _appel(
      'POST',
      '/api/app/certificat',
      jeton: jetonAcces,
      corps: {'clePublique': clePubliqueB64},
      refus: {
        401: 'La session a expiré. Reconnectez-vous.',
        // Le contrat : compte désactivé, revendeur révoqué, ou sans rôle d'app.
        403: "Ce revendeur n'est plus autorisé à émettre des licences : contactez le fournisseur.",
        // 422 : la clé envoyée est inutilisable. C'est un défaut de l'app, pas
        // une erreur de l'opérateur ; on le lui dit en ces termes.
        422: "Ce téléphone n'a pas pu présenter sa clé. Réinstallez l'application.",
      },
      definitifs: const {403},
    );
    return CertificatApp.deJson(reponse);
  }

  /// Ferme le client. À appeler quand l'app n'en a plus besoin.
  void fermer() => _client.close(force: true);

  /// Un appel, avec les refus du contrat traduits en phrases.
  Future<Map<String, dynamic>> _appel(
    String methode,
    String chemin, {
    Map<String, Object?>? corps,
    String? jeton,
    Map<int, String> refus = const {},
    Set<int> motifDuServeur = const {},
    Set<int> definitifs = const {},
    Set<int> expirees = const {},
  }) async {
    HttpClientResponse reponse;
    String texte;
    try {
      final requete = await _client.openUrl(methode, racine.resolve(chemin));
      requete.headers.set(HttpHeaders.acceptHeader, 'application/json');
      // Le jeton va dans l'en-tête, jamais dans l'URL : une URL est tracée.
      if (jeton != null) requete.headers.set(HttpHeaders.authorizationHeader, 'Bearer $jeton');
      if (corps != null) {
        requete.headers.contentType = ContentType.json;
        requete.write(jsonEncode(corps));
      }
      reponse = await requete.close();
      texte = await reponse.transform(utf8.decoder).join();
    } on SocketException {
      // Hors réseau : le cas normal sur un chantier, pas une panne.
      throw ErreurCrm('Le CRM est injoignable. Vérifiez le réseau.', reseau: true);
    } on HttpException {
      throw ErreurCrm('Le CRM est injoignable. Vérifiez le réseau.', reseau: true);
    }

    // Un refus prévu par le contrat devient la phrase qui lui correspond.
    final prevu = refus[reponse.statusCode];
    if (prevu != null) {
      // Une session expirée porte son propre type : l'appelant peut la
      // renouveler seul, là où un refus ordinaire demande une décision.
      if (expirees.contains(reponse.statusCode)) throw SessionExpiree(prevu);
      // Un refus définitif porte le sien : l'écran s'arrête au lieu de
      // proposer une reconnexion qui ne changerait rien.
      throw definitifs.contains(reponse.statusCode) ? RefusDeDroits(prevu) : ErreurCrm(prevu);
    }
    // Certains refus portent déjà une phrase juste : on la reprend telle quelle.
    if (motifDuServeur.contains(reponse.statusCode)) {
      final lu = jsonDecode(texte);
      final motif = lu is Map ? lu['detail'] : null;
      throw ErreurCrm(motif is String ? motif : 'Licence refusée par le CRM.');
    }
    if (reponse.statusCode >= 400) {
      throw ErreurCrm('Le CRM a refusé la demande (code ${reponse.statusCode}).');
    }

    final lu = jsonDecode(texte);
    if (lu is! Map<String, dynamic>) throw ErreurCrm('Réponse du CRM inattendue.');
    return lu;
  }
}
