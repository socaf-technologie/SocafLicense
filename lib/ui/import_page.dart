// Import of the reseller key (file or QR code created by ``license_generator.py reseller-add``).
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/license_core.dart';
import '../core/vault.dart';
import 'scan_page.dart';

class ImportPage extends StatefulWidget {
  const ImportPage({super.key, required this.vault, required this.onImported});

  final Vault vault;
  final VoidCallback onImported;

  @override
  State<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<ImportPage> {
  final _text = TextEditingController();
  String? _error;

  Future<void> _import(String content) async {
    try {
      final identity = ResellerIdentity.fromJson(content);
      await identity.verifyConsistency();
      await widget.vault.saveIdentity(identity);
      widget.onImported();
    } on LicenseException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _pickFile() async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    final path = files.isEmpty ? null : files.first.path;
    if (path != null) await _import(await File(path).readAsString());
  }

  Future<void> _scan() async {
    final value = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const ScanPage(title: 'Scanner la clé revendeur')));
    if (value != null) await _import(value);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('SOCAF Licences')),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        Text('Importez votre clé de revendeur', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        const Text('Le fournisseur vous a remis un fichier .reseller.json (ou un QR code). Cette clé vous permet '
            'd\'émettre des licences. Elle est stockée dans le coffre sécurisé du téléphone, protégée par votre code PIN. '
            'Supprimez ensuite le fichier reçu.'),
        const SizedBox(height: 20),
        FilledButton.icon(onPressed: _scan, icon: const Icon(Icons.qr_code_scanner), label: const Text('Scanner le QR code')),
        const SizedBox(height: 8),
        OutlinedButton.icon(onPressed: _pickFile, icon: const Icon(Icons.folder_open), label: const Text('Choisir le fichier')),
        const SizedBox(height: 20),
        TextField(controller: _text, maxLines: 4, decoration: const InputDecoration(labelText: 'ou collez le contenu', border: OutlineInputBorder())),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: () => _import(_text.text), child: const Text('Importer')),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ]),
    );
  }
}
