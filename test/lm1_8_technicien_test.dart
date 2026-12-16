// LM1-8 : la qualité affichée, et l'enregistrement du .lic sur le téléphone.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socaf_license/core/crm.dart';
import 'package:socaf_license/core/fichier_telephone.dart';
import 'package:socaf_license/core/license_core.dart';
import 'package:socaf_license/core/qualite.dart';

CompteApp compte({required String role, String nom = 'Awa Koné', String revendeurNom = 'SOCAF interne'}) => CompteApp(
      identifiant: 'a.kone',
      nom: nom,
      role: role,
      actif: true,
      revendeurId: 'R1',
      revendeurNom: revendeurNom,
      revendeurRevoque: false,
    );

final certificat = ResellerIdentity(
    id: 'rev-abidjan', name: 'Ets KONE Distribution', seed: Uint8List(32), cert: 'corps.signature');

void main() {
  group('la qualité affichée', () {
    test('un technicien est nommé « Technicien » et porte son propre nom', () {
      final q = Qualite.deCompte(compte(role: 'technicien'), certificat);
      expect(q.titre, 'Technicien');
      expect(q.nom, 'Awa Koné', reason: 'et non « SOCAF interne », qui est le revendeur interne');
      expect(q.libelle, 'Technicien : Awa Koné');
      expect(q.identifiant, 'a.kone');
      expect(q.estTechnicien, isTrue);
    });

    test('rien ne change pour un vrai revendeur', () {
      final q = Qualite.deCompte(compte(role: 'revendeur', nom: 'Awa Koné', revendeurNom: 'Ets KONE'), certificat);
      expect(q.libelle, 'Revendeur : Ets KONE Distribution');
      expect(q.identifiant, 'rev-abidjan');
      expect(q.estTechnicien, isFalse);
    });

    test('sans compte connu, on reste sur le revendeur du certificat', () {
      // Une session expirée, ou une identité importée par fichier avant LM1-3.
      final q = Qualite.deCompte(null, certificat);
      expect(q.libelle, 'Revendeur : Ets KONE Distribution');
    });

    test('la casse du rôle rendue par le CRM ne change rien', () {
      // Le contrat ne promet pas une forme précise.
      expect(Qualite.deCompte(compte(role: 'Technicien'), certificat).estTechnicien, isTrue);
      expect(Qualite.deCompte(compte(role: 'TECHNICIEN'), certificat).estTechnicien, isTrue);
    });

    test('estCompteTechnicien sert là où le certificat n\'est pas encore connu', () {
      expect(Qualite.estCompteTechnicien(compte(role: 'technicien')), isTrue);
      expect(Qualite.estCompteTechnicien(compte(role: 'revendeur')), isFalse);
    });
  });

  group('enregistrer le .lic sur le téléphone', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const canal = MethodChannel('socaf/fichiers');
    final messagerie = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => messagerie.setMockMethodCallHandler(canal, null));

    test('le nom et le contenu sont passés au téléphone, qui rend le chemin', () async {
      MethodCall? recu;
      messagerie.setMockMethodCallHandler(canal, (appel) async {
        recu = appel;
        return 'Download/SocafWeigh/licence_Ets_KONE.lic';
      });
      final chemin = await const FichierTelephone(canal)
          .enregistrerDansTelechargements(nom: 'licence_Ets_KONE.lic', contenu: 'SW2.abc\n');
      expect(recu!.method, 'enregistrerDansTelechargements');
      expect(recu!.arguments, {'nom': 'licence_Ets_KONE.lic', 'contenu': 'SW2.abc\n'});
      // Le chemin est rendu tel quel : c'est ce que la personne lira sur le PC.
      expect(chemin, 'Download/SocafWeigh/licence_Ets_KONE.lic');
    });

    test('un refus du téléphone devient un message pour l\'opérateur', () async {
      messagerie.setMockMethodCallHandler(canal, (appel) async {
        throw PlatformException(code: 'ecriture', message: 'Le dossier Téléchargements a refusé le fichier.');
      });
      await expectLater(
          const FichierTelephone(canal).enregistrerDansTelechargements(nom: 'x.lic', contenu: 'y'),
          throwsA(isA<ErreurEnregistrement>().having(
              (e) => e.message, 'message', 'Le dossier Téléchargements a refusé le fichier.')));
    });

    test('hors téléphone, on le dit plutôt que de faire croire à un succès', () async {
      // Aucun gestionnaire posé : le canal n'existe pas, comme sur un poste.
      await expectLater(
          const FichierTelephone(canal).enregistrerDansTelechargements(nom: 'x.lic', contenu: 'y'),
          throwsA(isA<ErreurEnregistrement>()));
    });

    test('un canal qui ne rend rien ne passe pas pour un succès', () async {
      messagerie.setMockMethodCallHandler(canal, (appel) async => null);
      await expectLater(
          const FichierTelephone(canal).enregistrerDansTelechargements(nom: 'x.lic', contenu: 'y'),
          throwsA(isA<ErreurEnregistrement>()));
    });
  });
}
