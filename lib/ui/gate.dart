// Start-up flow: import the reseller key -> create a PIN -> unlock -> home. The app locks again after 60 s away.
// LM1-2 : la connexion au compte du CRM passe devant. Une fois la session ouverte,
// l'app se déverrouille hors réseau par le code ou l'empreinte.
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';

import '../core/crm.dart';
import '../core/license_core.dart';
import '../core/vault.dart';
import 'connexion_page.dart';
import 'home.dart';
import 'import_page.dart';

class Gate extends StatefulWidget {
  const Gate({super.key});

  @override
  State<Gate> createState() => _GateState();
}

enum _Step { loading, connexion, import, createPin, locked, open }

class _GateState extends State<Gate> with WidgetsBindingObserver {
  final Vault _vault = Vault();
  _Step _step = _Step.loading;
  ResellerIdentity? _identity;

  /// LM1-8 : le compte du CRM dit la qualite, revendeur ou technicien.
  CompteApp? _compte;
  DateTime? _leftAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _leftAt = DateTime.now();
    if (state == AppLifecycleState.resumed && _step == _Step.open && _leftAt != null) {
      if (DateTime.now().difference(_leftAt!) > const Duration(seconds: 60)) setState(() => _step = _Step.locked);
    }
  }

  Future<void> _load() async {
    // LM1-1 : la clé du téléphone existe dès la première ouverture, avant même
    // qu'un compte soit connu. Le certificat viendra se poser dessus (LM1-3).
    await _vault.cleAppareil();
    // LM1-2 : la session décide ensuite de l'écran à montrer. Sans compte
    // connu, rien d'autre n'a de sens.
    final session = await _vault.chargerSession();  // null = personne n'est connecté.
    final identity = await _vault.loadIdentity();
    final hasPin = await _vault.hasPin();
    if (!mounted) return;
    setState(() {
      _identity = identity;
      _compte = session?.compte;
      if (session == null) {
        _step = _Step.connexion;
      } else if (identity == null) {
        // Le certificat n'arrive qu'en LM1-3 : l'import de fichier reste le secours.
        _step = _Step.import;
      } else {
        _step = hasPin ? _Step.locked : _Step.createPin;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    switch (_step) {
      case _Step.loading:
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      case _Step.connexion:
        return ConnexionPage(vault: _vault, onConnecte: _load);
      case _Step.import:
        return ImportPage(vault: _vault, onImported: _load);
      case _Step.createPin:
        return PinPage(vault: _vault, create: true, title: 'Créez votre code PIN', onDone: () => setState(() => _step = _Step.open));
      case _Step.locked:
        return PinPage(vault: _vault, create: false, title: 'Code PIN', onDone: () => setState(() => _step = _Step.open));
      case _Step.open:
        return HomePage(vault: _vault, identity: _identity!, compte: _compte,
            // LM2-6 : la session vient d'être effacée faute de renouvellement.
            // Relire décide du même coup de l'écran : ici, la connexion.
            onSessionPerdue: _load, onReset: () async {
          await _vault.wipe();
          _load();
        });
    }
  }
}

class PinPage extends StatefulWidget {
  const PinPage({super.key, required this.vault, required this.create, required this.title, required this.onDone});

  final Vault vault;
  final bool create;
  final String title;
  final VoidCallback onDone;

  @override
  State<PinPage> createState() => _PinPageState();
}

class _PinPageState extends State<PinPage> {
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!widget.create) _tryBiometric();
  }

  Future<void> _tryBiometric() async {
    if (!await widget.vault.biometricEnabled()) return;
    try {
      final ok = await LocalAuthentication().authenticate(localizedReason: 'Déverrouiller SOCAF Licences');
      if (ok && mounted) widget.onDone();
    } catch (_) {/* the PIN stays available */}
  }

  Future<void> _submit() async {
    final pin = _pin.text.trim();
    if (pin.length < 4) return setState(() => _error = 'Au moins 4 chiffres.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.create) {
        if (pin != _confirm.text.trim()) return setState(() => _error = 'Les deux codes sont différents.');
        await widget.vault.setPin(pin);
        widget.onDone();
      } else if (await widget.vault.checkPin(pin)) {
        widget.onDone();
      } else {
        setState(() {
          _error = 'Code incorrect.';
          _pin.clear();
        });
      }
    } on PinLockedException catch (e) {
      final s = e.until.difference(DateTime.now()).inSeconds;
      setState(() => _error = 'Trop d\'essais : réessayez dans $s s.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.lock_outline, size: 56),
                const SizedBox(height: 12),
                Text(widget.title, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 24),
                TextField(
                  controller: _pin,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 8,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Code PIN', border: OutlineInputBorder()),
                  onSubmitted: (_) => widget.create ? null : _submit(),
                ),
                if (widget.create) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _confirm,
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    maxLength: 8,
                    decoration: const InputDecoration(labelText: 'Confirmer le code', border: OutlineInputBorder()),
                  ),
                ],
                if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
                const SizedBox(height: 16),
                SizedBox(width: double.infinity, child: FilledButton(onPressed: _busy ? null : _submit, child: Text(widget.create ? 'Enregistrer' : 'Déverrouiller'))),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
