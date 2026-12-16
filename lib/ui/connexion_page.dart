// L'écran de connexion : un compte du CRM, revendeur ou technicien.
import 'package:flutter/material.dart';

import '../core/certificat.dart';
import '../core/crm.dart';
import '../core/license_core.dart';
import '../core/qualite.dart';
import '../core/vault.dart';

/// Demande l'identifiant et le mot de passe, puis ouvre la session.
///
/// LM1-2. Le mot de passe ne sert qu'à l'appel de `/api/login_check` : il n'est
/// ni gardé, ni réaffiché. Seuls les jetons et le compte vont au coffre.
class ConnexionPage extends StatefulWidget {
  /// [vault] : le coffre où la session sera écrite. [crm] : remplaçable pour
  /// les tests. [onConnecte] : appelé quand la session est ouverte.
  const ConnexionPage({super.key, required this.vault, required this.onConnecte, this.crm});

  /// Le coffre.
  final Vault vault;

  /// Le client du CRM ; par défaut celui de l'adresse du contrat.
  final Crm? crm;

  /// Appelé une fois la session écrite.
  final VoidCallback onConnecte;

  @override
  State<ConnexionPage> createState() => _ConnexionPageState();
}

class _ConnexionPageState extends State<ConnexionPage> {
  final _identifiant = TextEditingController();
  final _motDePasse = TextEditingController();
  String? _erreur;
  bool _occupe = false;

  @override
  void dispose() {
    _identifiant.dispose();
    _motDePasse.dispose();
    super.dispose();
  }
  Future<void> _connecter() async {
    final identifiant = _identifiant.text.trim();
    // Deux champs vides donneraient un 401 : autant le dire sans appeler.
    if (identifiant.isEmpty || _motDePasse.text.isEmpty) {
      return setState(() => _erreur = 'Entrez votre identifiant et votre mot de passe.');
    }
    setState(() {
      _occupe = true;
      _erreur = null;
    });
    final crm = widget.crm ?? Crm();
    try {
      final jetons = await crm.connexion(identifiant, _motDePasse.text);
      // Le compte dit le rôle et le revendeur : sans lui, on ne sait rien émettre.
      final compte = await crm.compte(jetons.acces);
      // LM2-1 : un compte désactivé ou un revendeur révoqué n'émettra rien.
      // On le dit ici, avant d'ouvrir la session : laisser entrer puis refuser
      // à l'émission ferait perdre le temps du revendeur devant son client.
      if (!compte.peutEmettre) {
        // LM1-8 : un technicien n'est pas le revendeur dont il porte le nom
        // interne. Lui annoncer « Le revendeur SOCAF interne n'est plus
        // autorisé » ne lui dirait rien de ce qui le concerne.
        throw RefusDeDroits(compte.revendeurRevoque
            ? (Qualite.estCompteTechnicien(compte)
                ? "Les licences ne peuvent plus être émises par ${compte.revendeurNom} : contactez le fournisseur."
                : "Le revendeur ${compte.revendeurNom} n'est plus autorisé à émettre des licences : contactez le fournisseur.")
            : "Ce compte a été désactivé : contactez le fournisseur.");
      }
      await widget.vault.enregistrerSession(jetons, compte);
      // LM1-3 : le certificat se demande à chaque connexion et se renouvelle.
      await recevoirCertificat(crm, widget.vault, jetons.acces);
      // Le mot de passe quitte la mémoire dès qu'il a servi.
      _motDePasse.clear();
      if (mounted) widget.onConnecte();
    } on ErreurCrm catch (e) {
      if (mounted) setState(() => _erreur = '$e');
    } on LicenseException catch (e) {
      // Le certificat reçu ne correspond pas à la clé de ce téléphone.
      if (mounted) setState(() => _erreur = e.message);
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('SOCAF Licences')),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        Text('Connectez-vous', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text("Utilisez le compte que le CRM vous a donné, revendeur ou technicien. "
            "Une fois connecté, l'application s'ouvre sans réseau par votre code ou votre empreinte."),
        const SizedBox(height: 20),
        TextField(
          controller: _identifiant,
          autocorrect: false,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Identifiant', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _motDePasse,
          obscureText: true, // Le mot de passe ne s'affiche jamais en clair.
          decoration: const InputDecoration(labelText: 'Mot de passe', border: OutlineInputBorder()),
          onSubmitted: (_) => _occupe ? null : _connecter(),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _occupe ? null : _connecter,
          child: _occupe
              ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Se connecter'),
        ),
        if (_erreur != null)
          Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_erreur!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ]),
    );
  }
}
