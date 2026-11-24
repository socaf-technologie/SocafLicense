import 'package:flutter/material.dart';

import 'ui/gate.dart';

void main() => runApp(const SocafLicenseApp());

class SocafLicenseApp extends StatelessWidget {
  const SocafLicenseApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SOCAF Licences',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF336791), useMaterial3: true),
      darkTheme: ThemeData(colorSchemeSeed: const Color(0xFF336791), brightness: Brightness.dark, useMaterial3: true),
      home: const Gate(),
    );
  }
}
