# SOCAF Licences (Android)

Application des **revendeurs** pour émettre les licences de SOCAF WEIGH AGRI. Les clés produites sont
acceptées par l'application Windows (format `SW2`, signature Ed25519 d'un revendeur certifié par le fournisseur).

## Mise en place d'un revendeur

1. Chez le fournisseur (PC de SocafWeigh) :
   ```
   .\.venv\Scripts\python.exe tools/license_generator.py reseller-add --name "Revendeur Abidjan" --until 2027-12-31
   ```
   Le fichier `tools/keys/resellers/<id>.reseller.json` contient la clé privée du revendeur : à lui envoyer
   uniquement, puis à supprimer de tout endroit non sûr. `--until` limite la période pendant laquelle il peut émettre
   (sans l'option : sans limite).
2. Sur le téléphone du revendeur : installer l'application, **importer la clé** (fichier ou QR code), créer un code PIN.
   La clé reste dans le coffre sécurisé Android, l'écran ne peut pas être capturé, l'application se reverrouille
   après 60 s en arrière-plan, et 5 codes faux bloquent l'accès pendant un délai croissant.
3. Pour retirer un revendeur : ajouter son identifiant à `REVOKED_RESELLERS` dans
   `SocafWeigh/src/socaf_weigh/shared/licensing/public_key.py` (effet à la prochaine version de l'application Windows).

## Émettre une licence

1. Sur l'écran d'activation de l'application Windows, un **QR code** et le code machine du disque sont affichés.
2. Dans l'application : *Nouvelle licence* → scanner le QR code (ou saisir le code) → référence de l'entreprise
   (la sienne si elle a déjà une licence, sinon *Nouvelle*) → nom et téléphone de l'entreprise → formule
   (Local, Pro, Cloud, Enterprise) → validité (1 an, jusqu'à une date, illimitée) → *Générer*.
   La licence suit le format unique de `socafweigh-contracts` (`contracts/socafweigh/03-formats-json.md`, § 1) :
   `plan` et `company` (`ref`, `name`, `contact1`) sont obligatoires pour le raccordement au serveur.
3. Partager la clé (WhatsApp, e-mail, SMS), l'envoyer en fichier `.lic`, ou la faire scanner (QR code).
   Le client la colle (ou charge le fichier) dans l'écran d'activation.

## Développement

```
flutter test        # inclut le test croisé avec la référence Python (test/vectors/license_vectors.json)
flutter analyze
flutter build apk
```

`test/vectors/license_vectors.json` est écrit par `SocafWeigh/tests/unit/test_license_resellers.py` : la même clé
doit sortir, octet pour octet, de l'implémentation Dart (`lib/core/license_core.dart`).
Sous Windows, si le projet et le cache pub sont sur deux disques, `kotlin.incremental=false` (déjà configuré)
évite une erreur de compilation Kotlin.
