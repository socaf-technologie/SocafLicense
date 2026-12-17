// Home: new licence, history of the licences issued, settings.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../core/crm.dart';
import '../core/envoi_automatique.dart';
import '../core/fichier_telephone.dart';
import '../core/file_envoi.dart';
import '../core/license_core.dart';
import '../core/qualite.dart';
import '../core/vault.dart';
import 'scan_page.dart';

class HomePage extends StatefulWidget {
  const HomePage(
      {super.key,
      required this.vault,
      required this.identity,
      required this.compte,
      required this.onReset,
      required this.onSessionPerdue});

  final Vault vault;
  final ResellerIdentity identity;

  /// Le compte du CRM, ou `null` si la session n'est pas connue (LM1-8).
  final CompteApp? compte;
  final Future<void> Function() onReset;

  /// LM2-6 : appelé quand la session a été effacée faute de renouvellement.
  /// La porte relit alors l'état et montre l'écran de connexion, au lieu de
  /// laisser l'opérateur devant un compteur qui ne descend jamais.
  final VoidCallback onSessionPerdue;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  int _tab = 0;
  int _historyVersion = 0;

  /// LM1-8 : la qualite sous laquelle la personne agit. Elle ne depend que
  /// du compte et du certificat, qui ne changent pas tant qu'on reste ici.
  late final Qualite _qualite = Qualite.deCompte(widget.compte, widget.identity);

  /// LM1-6 : un seul envoyeur pour toute la page, donc un seul garde contre
  /// les passages simultanés. Le bouton « Envoyer au CRM » emprunte le même.
  late final EnvoiAutomatique _envoi = EnvoiAutomatique(widget.vault);

  @override
  void initState() {
    super.initState();
    // Le retour au premier plan est l'un des trois déclencheurs.
    WidgetsBinding.instance.addObserver(this);
    // L'ouverture de l'app en est un autre : ce qui attendait part ici.
    _envoyerEnFond();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState etat) {
    // Le réseau est souvent revenu pendant que l'app dormait.
    if (etat == AppLifecycleState.resumed) _envoyerEnFond();
  }

  /// Lance un passage sans rien attendre de lui : aucune attente, aucun
  /// message. L'historique n'est relu que si quelque chose est parti.
  Future<void> _envoyerEnFond() async {
    final declenchement = await _envoi.declencher();
    // LM2-6 : le seul ennui qu'un envoi de fond ne doit pas taire. Sans cela
    // l'opérateur reste devant un compteur figé, sans moyen de se reconnecter.
    if (declenchement.motif == MotifSansPassage.sessionPerdue) {
      if (mounted) widget.onSessionPerdue();
      return;
    }
    final resultat = declenchement.resultat;
    if (resultat != null && resultat.transmises > 0 && mounted) {
      setState(() => _historyVersion++);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      NewLicenseTab(
          vault: widget.vault,
          identity: widget.identity,
          onIssued: () {
            setState(() => _historyVersion++);
            // Le troisième déclencheur : une licence vient d'être émise.
            // L'émission n'attend pas l'envoi, elle est déjà faite.
            _envoyerEnFond();
          }),
      HistoryTab(
          key: ValueKey(_historyVersion),
          vault: widget.vault,
          identity: widget.identity,
          envoi: _envoi,
          onChanged: () => setState(() => _historyVersion++)),
      SettingsTab(vault: widget.vault, identity: widget.identity, qualite: _qualite, onReset: widget.onReset),
    ];
    return Scaffold(
      // LM1-8 : « Technicien : son nom » pour un technicien ; rien ne change
      // pour un vrai revendeur.
      appBar: AppBar(title: Text(_qualite.libelle)),
      body: pages[_tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.vpn_key_outlined), label: 'Nouvelle licence'),
          NavigationDestination(icon: Icon(Icons.history), label: 'Historique'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Paramètres'),
        ],
      ),
    );
  }
}

enum Validity { year, date, perpetual }

/// Name of the company of a licence (format 03-formats-json.md), or "customer" for the keys issued before it.
String licenceName(Map<String, Object?> payload) {
  final company = payload['company'];
  return company is Map ? '${company['name']}' : '${payload['customer'] ?? ''}';
}

class NewLicenseTab extends StatefulWidget {
  const NewLicenseTab({super.key, required this.vault, required this.identity, required this.onIssued});

  final Vault vault;
  final ResellerIdentity identity;
  final VoidCallback onIssued;

  @override
  State<NewLicenseTab> createState() => _NewLicenseTabState();
}

class _NewLicenseTabState extends State<NewLicenseTab> {
  final _machine = TextEditingController();
  final _ref = TextEditingController();
  final _company = TextEditingController();
  final _phone = TextEditingController();
  String? _plan;
  Validity _validity = Validity.year;
  DateTime? _date;
  String? _error;
  bool _busy = false;

  Future<void> _scan() async {
    final value = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const ScanPage(title: 'Scanner le code machine')));
    if (value == null) return;
    final code = parseMachineCode(value);
    setState(() {
      if (code == null) {
        _error = 'Ce QR code n\'est pas un code machine SOCAF.';
      } else {
        _machine.text = code;
        _error = null;
      }
    });
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
        context: context, initialDate: _date ?? addYears(now, 1), firstDate: now.add(const Duration(days: 1)), lastDate: addYears(now, 20));
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _generate() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final now = DateTime.now();
      final DateTime? expires = switch (_validity) {
        Validity.year => addYears(now, 1),
        Validity.date => _date ?? (throw LicenseException('Choisissez la date d\'expiration.')),
        Validity.perpetual => null,
      };
      final issued = await issueLicense(widget.identity,
          machine: _machine.text,
          companyRef: _ref.text,
          companyName: _company.text,
          companyPhone: _phone.text,
          plan: _plan ?? '',
          expires: expires);
      await widget.vault.addHistory(HistoryEntry(
          date: issued.payload['issued'] as String,
          customer: licenceName(issued.payload),
          machine: issued.payload['machine'] as String,
          expires: issued.payload['expires'] as String?,
          key: issued.key,
          plan: issued.payload['plan'] as String?));
      widget.onIssued();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ResultPage(issued: issued)));
    } on LicenseException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // LM2-1 : le certificat est-il échu ? On le regarde avant la saisie, pas
    // après. Un revendeur qui remplit cinq champs devant son client pour
    // apprendre ensuite qu'il ne pouvait rien émettre a perdu sa visite.
    final until = widget.identity.validUntil;
    final aujourdhui = DateTime.now();
    final echu = until != null && DateTime(aujourdhui.year, aujourdhui.month, aujourdhui.day).isAfter(until);
    return ListView(padding: const EdgeInsets.all(20), children: [
      if (echu)
        Card(
          color: Theme.of(context).colorScheme.errorContainer,
          margin: const EdgeInsets.only(bottom: 16),
          child: ListTile(
            leading: Icon(Icons.gpp_bad_outlined, color: Theme.of(context).colorScheme.onErrorContainer),
            title: Text('Certificat expiré le ${_jour(until)}',
                style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer)),
            subtitle: Text(
                "Vous ne pouvez plus émettre de licence. Contactez le fournisseur pour le renouveler ; "
                "reconnectez-vous ensuite pour recevoir le nouveau certificat.",
                style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer)),
          ),
        ),
      TextField(
        controller: _machine,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(
          labelText: 'Code machine du client',
          hintText: 'A50CC-45153-37664-AE4FC',
          border: const OutlineInputBorder(),
          suffixIcon: IconButton(icon: const Icon(Icons.qr_code_scanner), tooltip: 'Scanner', onPressed: _scan),
        ),
      ),
      const SizedBox(height: 14),
      TextField(
        controller: _ref,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(
          labelText: "Référence de l'entreprise",
          hintText: 'CD3J89VWMP',
          helperText: "Celle de l'entreprise si elle a déjà une licence ; sinon, une nouvelle.",
          border: const OutlineInputBorder(),
          suffixIcon: TextButton(onPressed: () => setState(() => _ref.text = newCompanyRef()), child: const Text('Nouvelle')),
        ),
      ),
      const SizedBox(height: 14),
      TextField(controller: _company, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: "Nom de l'entreprise", border: OutlineInputBorder())),
      const SizedBox(height: 14),
      TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: "Téléphone de l'entreprise", hintText: '0708091011', helperText: '10 chiffres, sans +225', border: OutlineInputBorder())),
      const SizedBox(height: 18),
      Text('Formule', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 6),
      SegmentedButton<String>(
        segments: [for (final p in plans) ButtonSegment(value: p, label: Text(planLabels[p]!))],
        selected: {?_plan},
        emptySelectionAllowed: true,
        onSelectionChanged: (s) => setState(() => _plan = s.isEmpty ? _plan : s.first),
      ),
      const SizedBox(height: 18),
      Text('Validité', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 6),
      SegmentedButton<Validity>(
        segments: const [
          ButtonSegment(value: Validity.year, label: Text('1 an')),
          ButtonSegment(value: Validity.date, label: Text('Jusqu\'au…')),
          ButtonSegment(value: Validity.perpetual, label: Text('Illimitée')),
        ],
        selected: {_validity},
        onSelectionChanged: (s) => setState(() => _validity = s.first),
      ),
      if (_validity == Validity.date)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: OutlinedButton.icon(
              onPressed: _pickDate, icon: const Icon(Icons.event), label: Text(_date == null ? 'Choisir la date' : '${_date!.day.toString().padLeft(2, '0')}/${_date!.month.toString().padLeft(2, '0')}/${_date!.year}')),
        ),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      const SizedBox(height: 22),
      FilledButton.icon(
          // Échu : le bouton ne répond plus. L'avertissement en haut dit pourquoi.
          onPressed: _busy || echu ? null : _generate,
          icon: const Icon(Icons.verified_outlined),
          label: const Text('Générer la licence')),
    ]);
  }
}

/// La date au format du pays : 25/12/2026 (LM2-1).
String _jour(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

class ResultPage extends StatelessWidget {
  const ResultPage({super.key, required this.issued});

  final IssuedLicense issued;

  /// Le nom du fichier .lic, le même pour le partage et l'enregistrement.
  String get _nomFichier =>
      'licence_${licenceName(issued.payload).replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}.lic';

  /// Le contenu du fichier .lic : la clé, et rien d'autre.
  String get _contenuFichier => '${issued.key}\n';

  Future<void> _shareFile(BuildContext context) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$_nomFichier');
    await file.writeAsString(_contenuFichier);
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], text: 'Licence SOCAF WEIGH AGRI'));
  }

  /// LM1-8 : écrit le .lic dans « Téléchargements », que le PC voit par câble.
  ///
  /// C'est le chemin du technicien chez un client sans internet : il branche le
  /// téléphone plutôt que de « partager » vers une application qui, elle,
  /// demanderait un réseau.
  Future<void> _enregistrerSurTelephone(BuildContext context) async {
    String message;
    try {
      final chemin = await const FichierTelephone()
          .enregistrerDansTelechargements(nom: _nomFichier, contenu: _contenuFichier);
      // Le chemin est dit en entier : le technicien doit le retrouver sur le PC.
      message = 'Enregistré dans $chemin';
    } on ErreurEnregistrement catch (erreur) {
      message = erreur.message;
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = issued.payload;
    final expires = p['expires'] as String?;
    return Scaffold(
      appBar: AppBar(title: const Text('Licence générée')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Text(licenceName(p), style: Theme.of(context).textTheme.titleLarge),
        if (p['company'] is Map) Text("Référence : ${(p['company'] as Map)['ref']} · Tél. : ${(p['company'] as Map)['contact1']}"),
        if (p['plan'] != null) Text('Formule : ${planLabels[p['plan']] ?? p['plan']}'),
        Text('Disque : ${p['machine']}'),
        Text(expires == null ? 'Validité : illimitée' : 'Expire le $expires'),
        const SizedBox(height: 16),
        Center(child: Container(color: Colors.white, padding: const EdgeInsets.all(8), child: QrImageView(data: issued.key, size: 280, errorCorrectionLevel: QrErrorCorrectLevel.L))),
        const SizedBox(height: 16),
        SelectableText(issued.key, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
        const SizedBox(height: 16),
        Wrap(spacing: 10, runSpacing: 10, children: [
          FilledButton.icon(
              onPressed: () => SharePlus.instance.share(ShareParams(text: issued.key, subject: 'Licence SOCAF WEIGH AGRI')),
              icon: const Icon(Icons.share),
              label: const Text('Partager la clé')),
          OutlinedButton.icon(onPressed: () => _shareFile(context), icon: const Icon(Icons.attach_file), label: const Text('Envoyer le fichier .lic')),
          // LM1-8 : le chemin du technicien, sans réseau et sans autre app.
          OutlinedButton.icon(
              onPressed: () => _enregistrerSurTelephone(context),
              icon: const Icon(Icons.save_alt),
              label: const Text('Enregistrer sur le téléphone')),
          OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: issued.key));
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Clé copiée.')));
              },
              icon: const Icon(Icons.copy),
              label: const Text('Copier')),
        ]),
      ]),
    );
  }
}

class HistoryTab extends StatelessWidget {
  const HistoryTab({super.key, required this.vault, required this.identity, required this.envoi, required this.onChanged});

  final Vault vault;
  final ResellerIdentity identity;

  /// L'envoyeur de la page, partagé avec les envois de fond (LM1-6).
  final EnvoiAutomatique envoi;

  /// Appelé après un envoi, pour relire la file (LM1-4).
  final VoidCallback onChanged;

  /// File for the vendor's licence manager: every key issued on this phone (duplicates are ignored on import).
  Future<void> _export(List<HistoryEntry> items) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/historique_${identity.id}.json');
    await file.writeAsString(jsonEncode({'v': 1, 'reseller': identity.name, 'keys': [for (final e in items) e.key]}));
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], text: 'Historique des licences - ${identity.name}'));
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<HistoryEntry>>(
      future: vault.history(),
      builder: (context, snapshot) {
        final items = snapshot.data ?? const <HistoryEntry>[];
        if (items.isEmpty) return const Center(child: Text('Aucune licence émise.'));
        return ListView.separated(
          itemCount: items.length + 1,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            if (index == 0) {
              // Le nombre de licences qui n'ont pas encore atteint le registre.
              final attente = items.where((e) => !e.transmise).length;
              return Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (attente > 0) BoutonEnvoi(envoi: envoi, attente: attente, onEnvoye: onChanged),
                  if (attente > 0) const SizedBox(height: 8),
                  OutlinedButton.icon(onPressed: () => _export(items), icon: const Icon(Icons.upload_file), label: const Text("Exporter l'historique (pour le fournisseur)")),
                ]),
              );
            }
            final e = items[index - 1];
            return ListTile(
              title: Text(e.customer),
              // LM2-2 : client, formule, date et état, les quatre informations
              // qu'un revendeur cherche dans son historique. L'état d'envoi est
              // ce qu'il vérifie avant de quitter un chantier.
              subtitle: Text('${e.formule} · ${e.machine}\nÉmise le ${e.date}'
                  ' · ${e.expires == null ? 'illimitée' : 'expire le ${e.expires}'}'
                  ' · ${e.transmise ? 'transmise' : 'à envoyer'}'),
              isThreeLine: true,
              trailing: IconButton(
                  icon: const Icon(Icons.share), onPressed: () => SharePlus.instance.share(ShareParams(text: e.key, subject: 'Licence SOCAF WEIGH AGRI'))),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ResultPage(issued: IssuedLicense(key: e.key, payload: {'customer': e.customer, 'machine': e.machine, 'expires': e.expires})))),
            );
          },
        );
      },
    );
  }
}

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key, required this.vault, required this.identity, required this.qualite, required this.onReset});

  final Vault vault;
  final ResellerIdentity identity;

  /// La qualite de la personne connectee (LM1-8).
  final Qualite qualite;
  final Future<void> Function() onReset;

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  bool _biometric = false;

  @override
  void initState() {
    super.initState();
    widget.vault.biometricEnabled().then((v) => mounted ? setState(() => _biometric = v) : null);
  }

  @override
  Widget build(BuildContext context) {
    final until = widget.identity.validUntil;
    return ListView(padding: const EdgeInsets.all(20), children: [
      // LM1-8 : « Technicien » et son nom pour un technicien, le revendeur sinon.
      ListTile(
          title: Text(widget.qualite.titre),
          subtitle: Text('${widget.qualite.nom} (${widget.qualite.identifiant})')),
      ListTile(
          title: const Text('Certificat'),
          subtitle: Text(until == null ? 'Sans date limite' : 'Valable pour émettre jusqu\'au ${until.day.toString().padLeft(2, '0')}/${until.month.toString().padLeft(2, '0')}/${until.year}')),
      SwitchListTile(
          title: const Text('Déverrouiller avec l\'empreinte / le visage'),
          value: _biometric,
          onChanged: (v) async {
            await widget.vault.setBiometric(v);
            setState(() => _biometric = v);
          }),
      const SizedBox(height: 16),
      OutlinedButton.icon(
        icon: const Icon(Icons.delete_outline),
        label: const Text('Effacer la clé et l\'historique'),
        onPressed: () async {
          final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                    title: const Text('Tout effacer ?'),
                    content: const Text('La clé revendeur, le code PIN et l\'historique seront supprimés de ce téléphone. Il faudra réimporter la clé.'),
                    actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Effacer'))],
                  ));
          if (ok == true) await widget.onReset();
        },
      ),
    ]);
  }
}

/// Le bouton qui vide la file des licences à envoyer (LM1-4).
///
/// LM1-6 : il reste, parce qu'un envoi voulu doit rester possible et dire ce
/// qu'il a fait. Il emprunte l'envoyeur de la page, donc son garde : il ne
/// peut pas doubler un envoi de fond.
class BoutonEnvoi extends StatefulWidget {
  /// [attente] : combien de licences attendent. [onEnvoye] : relire la file.
  const BoutonEnvoi({super.key, required this.envoi, required this.attente, required this.onEnvoye});

  /// L'envoyeur partagé de la page.
  final EnvoiAutomatique envoi;

  /// Le nombre de licences en attente, montré sur le bouton.
  final int attente;

  /// Appelé après le passage, qu'il ait tout transmis ou non.
  final VoidCallback onEnvoye;

  @override
  State<BoutonEnvoi> createState() => _BoutonEnvoiState();
}

class _BoutonEnvoiState extends State<BoutonEnvoi> {
  bool _occupe = false;

  Future<void> _envoyer() async {
    setState(() => _occupe = true);
    try {
      final declenchement = await widget.envoi.declencher();
      final resultat = declenchement.resultat;
      // Pas de passage : l'opérateur a droit à la vraie raison.
      if (resultat == null) return _dire(_raison(declenchement.motif));
      _dire(_phrase(resultat));
      widget.onEnvoye();
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  /// Ce qu'on dit quand la file n'est pas passée.
  String _raison(MotifSansPassage? motif) => switch (motif) {
        MotifSansPassage.dejaEnCours => 'Un envoi est déjà en cours.',
        MotifSansPassage.pasDeSession => 'Reconnectez-vous pour envoyer les licences.',
        MotifSansPassage.sessionPerdue => 'La session a expiré. Reconnectez-vous ; vos licences restent en attente.',
        _ => "L'envoi n'a pas pu se faire. Les licences restent en attente.",
      };

  /// Ce qu'on dit à l'opérateur après un passage.
  String _phrase(ResultatEnvoi resultat) {
    final debut = resultat.transmises == 0
        ? 'Aucune licence transmise'
        : '${resultat.transmises} licence${resultat.transmises > 1 ? 's' : ''} transmise${resultat.transmises > 1 ? 's' : ''}';
    if (resultat.reseauCoupe) return '$debut. Le CRM est injoignable : le reste attend le réseau.';
    if (resultat.refusees.isNotEmpty) return '$debut. Refus : ${resultat.refusees.join(' ; ')}';
    return '$debut.';
  }

  void _dire(String texte) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texte)));
  }

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: _occupe ? null : _envoyer,
      icon: const Icon(Icons.cloud_upload),
      label: Text(_occupe ? 'Envoi en cours…' : 'Envoyer au CRM (${widget.attente})'),
    );
  }
}
