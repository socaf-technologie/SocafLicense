// LM1-8 : sous quelle qualité la personne connectée agit, revendeur ou technicien.
import 'crm.dart';
import 'license_core.dart';

/// La qualité de la personne connectée, telle que l'app doit la nommer.
///
/// LM1-8. Un technicien est un employé de SOCAF qui active SocafWeigh chez un
/// client ; il travaille avec le revendeur interne « SOCAF interne », qui n'est
/// pas son nom et ne doit pas s'afficher à sa place. Un vrai revendeur, lui, ne
/// voit rien changer : c'est la règle que cette classe doit tenir.
class Qualite {
  /// [titre] est « Technicien » ou « Revendeur », [nom] la personne ou
  /// l'entreprise, [identifiant] ce qui la désigne au CRM.
  const Qualite({required this.titre, required this.nom, required this.identifiant});

  /// « Technicien » ou « Revendeur » : le mot qui précède le nom.
  final String titre;

  /// Le nom montré : celui du technicien, ou celui du revendeur.
  final String nom;

  /// L'identifiant montré à côté du nom, dans les réglages.
  final String identifiant;

  /// Vrai pour un technicien ; sert aux messages qui doivent changer de ton.
  bool get estTechnicien => titre == 'Technicien';

  /// Ce qui s'affiche en haut de l'accueil : « Technicien : Awa Koné ».
  String get libelle => '$titre : $nom';

  /// Vrai si ce compte est celui d'un technicien.
  ///
  /// Sert là où le certificat n'est pas encore connu — à la connexion, par
  /// exemple — et où seul le ton du message dépend de la qualité.
  static bool estCompteTechnicien(CompteApp compte) => compte.role.toLowerCase() == 'technicien';

  /// Déduite du compte rendu par le CRM et du certificat du téléphone.
  ///
  /// Sans compte connu — un téléphone dont la session a expiré, ou une identité
  /// importée par fichier avant LM1-3 — on reste sur le revendeur du
  /// certificat : c'est ce que l'app savait faire avant LM1-8, et un technicien
  /// sans session n'émet de toute façon rien.
  factory Qualite.deCompte(CompteApp? compte, ResellerIdentity identite) {
    // Le rôle vient du CRM ; il est comparé sans tenir compte de la casse,
    // le contrat ne promettant pas une forme précise.
    if (compte != null && compte.role.toLowerCase() == 'technicien') {
      return Qualite(titre: 'Technicien', nom: compte.nom, identifiant: compte.identifiant);
    }
    return Qualite(titre: 'Revendeur', nom: identite.name, identifiant: identite.id);
  }
}
