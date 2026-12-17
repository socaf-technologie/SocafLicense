// LM1-6 : la file des licences part seule, sans que personne n'appuie.
import 'crm.dart';
import 'file_envoi.dart';
import 'vault.dart';

/// Pourquoi un déclenchement n'a donné aucun passage de la file.
///
/// Aucun de ces trois cas n'est une anomalie : la file reste entière et le
/// prochain déclencheur la reprendra.
enum MotifSansPassage {
  /// Un passage était déjà en cours : celui-ci repart les mains vides.
  dejaEnCours,

  /// Personne n'est connecté, donc aucun jeton d'accès à présenter au CRM.
  pasDeSession,

  /// Le passage s'est interrompu d'une manière qu'un envoi de fond tait.
  echec,

  /// La session ne vaut plus rien et le renouvellement l'a confirmé (LM2-6).
  ///
  /// Elle vient d'être effacée, la file et la clé restées entières : l'écran
  /// de connexion doit revenir, sans quoi l'opérateur n'a aucun moyen de la
  /// rouvrir et ses licences dorment sur le téléphone.
  sessionPerdue,
}

/// Ce qu'un appel à [EnvoiAutomatique.declencher] a donné.
///
/// Soit la file est passée, et [resultat] en rend compte ; soit elle n'est pas
/// passée, et [motif] dit pourquoi. Jamais les deux, jamais aucun des deux.
class Declenchement {
  /// La file est passée : voici son compte rendu.
  const Declenchement.passe(ResultatEnvoi this.resultat) : motif = null;

  /// La file n'est pas passée, pour la raison donnée.
  const Declenchement.sansPassage(MotifSansPassage this.motif) : resultat = null;

  /// Le compte rendu du passage, ou `null` s'il n'a pas eu lieu.
  final ResultatEnvoi? resultat;

  /// La raison de l'absence de passage, ou `null` si la file est passée.
  final MotifSansPassage? motif;

  /// Vrai quand la file est effectivement passée.
  bool get aPasse => resultat != null;
}

/// Vide la file des licences au CRM, de lui-même et sans jamais gêner.
///
/// LM1-6. Trois moments le déclenchent : une émission vient d'avoir lieu,
/// l'app s'ouvre, l'app revient au premier plan. Le bouton « Envoyer au CRM »
/// reste et passe par ici lui aussi, de sorte que deux envois ne se croisent
/// jamais : le garde est unique parce que l'objet l'est.
///
/// LM2-6 ajoute le cas qui manquait : un technicien resté hors réseau toute la
/// journée retrouve un jeton d'accès périmé. La file se renouvelle alors elle
/// même, une fois, et repart ; et si le jeton long est mort lui aussi, la
/// session est effacée pour que l'écran de connexion revienne.
///
/// Deux règles tiennent tout le reste. L'émission hors réseau ne doit jamais
/// attendre cet objet : [declencher] ne lève donc aucune exception, quoi qu'il
/// arrive. Et un passage ne doit jamais doubler un autre : un appel qui tombe
/// pendant un passage en cours repart aussitôt, les mains vides.
class EnvoiAutomatique {
  /// [vault] porte la file et la session ; [fabriqueCrm] ouvre le client du
  /// CRM, remplacée en test par un client qui vise un serveur local.
  EnvoiAutomatique(this.vault, {Crm Function()? fabriqueCrm}) : _fabriqueCrm = fabriqueCrm ?? Crm.new;

  /// Le coffre : la file des licences et les jetons de la session.
  final Vault vault;

  /// De quoi ouvrir un client du CRM pour la durée d'un passage.
  final Crm Function() _fabriqueCrm;

  /// Vrai pendant un passage : c'est le garde contre les envois simultanés.
  bool _enCours = false;

  /// Dit si un passage est en cours, pour griser le bouton.
  bool get enCours => _enCours;

  /// Tente un passage de la file et dit ce qu'il en est.
  ///
  /// La file reste intacte quoi qu'il arrive : une licence n'est marquée
  /// transmise qu'après l'accord du CRM, et le contrat veut qu'une licence
  /// déjà connue rende 200, si bien que rejouer la file ne crée pas de
  /// doublon.
  Future<Declenchement> declencher() async {
    // Le garde, avant tout le reste : deux déclencheurs peuvent tomber
    // ensemble, par exemple une émission suivie d'un retour au premier plan.
    if (_enCours) return const Declenchement.sansPassage(MotifSansPassage.dejaEnCours);
    _enCours = true;
    Crm? crm;
    try {
      // Sans session il n'y a pas de jeton d'accès : rien à tenter.
      final session = await vault.chargerSession();
      if (session == null) return const Declenchement.sansPassage(MotifSansPassage.pasDeSession);
      crm = _fabriqueCrm();
      final file = FileEnvoi(vault, crm);
      final premier = await file.vider(session.jetons.acces);
      // Le cas ordinaire : rien à renouveler, le compte rendu part tel quel.
      if (!premier.sessionExpiree) return Declenchement.passe(premier);

      // Le jeton d'accès a vécu. Le jeton long en obtient un neuf sans
      // déranger personne, et la file repart aussitôt derrière.
      final Jetons neufs;
      try {
        neufs = await crm.renouveler(session.jetons.renouvellement);
      } on ErreurCrm catch (erreur) {
        // Une coupure pendant le renouvellement n'apprend rien sur la session :
        // on garde tout en l'état et le prochain déclencheur réessaiera.
        if (erreur.reseau) return Declenchement.passe(premier);
        // Le jeton long est mort lui aussi : la session n'est plus
        // récupérable. On efface la session seule — la file des licences et la
        // clé du téléphone restent — pour que la connexion redevienne possible.
        await vault.oublierSession();
        return const Declenchement.sansPassage(MotifSansPassage.sessionPerdue);
      }
      await vault.enregistrerSession(neufs, session.compte);
      return Declenchement.passe(await file.vider(neufs.acces));
    } catch (_) {
      // Un envoi de fond ne remonte pas ses ennuis : il ne doit jamais
      // empêcher d'émettre une licence hors réseau. Le bouton, lui, reste
      // là pour un envoi voulu, et dira que le passage n'a pas eu lieu.
      return const Declenchement.sansPassage(MotifSansPassage.echec);
    } finally {
      // Le client se ferme même en cas d'échec, et le garde se lève toujours.
      crm?.fermer();
      _enCours = false;
    }
  }
}
