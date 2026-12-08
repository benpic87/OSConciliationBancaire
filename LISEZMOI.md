# ComptaFactures pour Mac : rapprochement du relevé de carte de crédit

Version macOS (Swift, SwiftUI) de l'application Windows ComptaFactures. Mêmes règles, même logique, même rapport; seule la source des courriels change : **Mail d'Apple** remplace Outlook.

Pour chaque dépense du relevé, l'application :

1. cherche la facture dans **Mail** (AppleScript, aucune API ni autorisation externe : les comptes déjà configurés dans Mail sont utilisés) : objet, corps, montants des pièces jointes PDF ;
2. classe les pièces dans `Pièces justificatives/AAAA-MM/` sous le nom `AAAA-MM-JJ_Fournisseur_Montant.pdf` (ou `.eml` si la facture est dans le corps du courriel; un `.eml` s'ouvre dans Mail) ;
3. produit `Rapprochement AAAA-MM.xlsx` : Trouvée (vert), À vérifier (jaune), Manquante (rouge), avec un lien vers chaque pièce.

Les dépenses manquantes affichent le lien du portail du fournisseur (double-clic dans la grille).

> Pourquoi pas iPhone ou iPad ? Sur iOS, aucune application tierce ne peut lire la boîte de Mail : Apple n'offre aucune interface pour cela. La seule voie serait IMAP avec les identifiants du compte, ce que l'application Windows évitait justement. L'équivalent fidèle est donc une application Mac.

## Compilation

Prérequis : macOS 13 ou plus récent, Xcode 15+ (ou les outils en ligne de commande Xcode).

```
./construire.sh
open ComptaFactures.app
```

Le script compile avec `swift build`, assemble `ComptaFactures.app` et le signe de façon ad hoc. La signature est nécessaire pour que macOS rattache l'autorisation « Automatisation » à l'application. On peut aussi ouvrir le dossier dans Xcode (Fichier > Ouvrir, choisir `Package.swift`) et lancer la cible `ComptaFactures`.

## Installeur pour un autre Mac

`./creer-installeur.sh` produit `dist/ComptaFactures-<version>.dmg` : application universelle (Mac Apple et Intel), macOS 13 ou plus récent. La personne ouvre le DMG et glisse ComptaFactures dans Applications.

Sans certificat « Developer ID », l'application est signée ad hoc et macOS la bloque au premier lancement (« Apple n'a pas pu vérifier… »). Pour l'autoriser une fois : Réglages Système > Confidentialité et sécurité > en bas, « Ouvrir quand même », puis confirmer. Ou, dans le Terminal : `xattr -dr com.apple.quarantine /Applications/ComptaFactures.app`.

Pour une distribution sans avertissement, il faut un compte Apple Developer Program : le script utilise alors automatiquement le certificat « Developer ID Application » et indique la commande de notarisation.

## Préparation (une seule fois)

**Relevé BNC.** Dans Banque Nationale en ligne, exporte les transactions de la carte au format **OFX ou QFX** (le plus fiable). À défaut, le CSV fonctionne aussi : l'application repère elle-même les colonnes date, description et débit ou montant.

**Twilio.** Dans la console, sous Billing, active l'envoi mensuel de la facture PDF par courriel. Les factures arriveront alors dans Mail et seront trouvées automatiquement.

**AWS.** L'application n'interroge plus l'API AWS : les factures AWS sont cherchées dans Mail comme celles des autres fournisseurs (active l'envoi des factures par courriel dans la console AWS, sous Billing > Préférences). Si rien n'est trouvé, un double-clic ouvre le portail de facturation AWS.

**Mail.** Mail doit être ouvert (ou au moins installé : AppleScript le lance). Au premier rapprochement, macOS demande « ComptaFactures souhaite contrôler Mail » : accepte. Si tu as refusé, réactive-la dans Réglages Système > Confidentialité et sécurité > Automatisation > ComptaFactures > Mail.

Les courriels doivent être téléchargés localement pour que leur contenu et leurs pièces jointes soient lisibles (Mail > Réglages > Comptes > Réglages de la boîte > « Télécharger les pièces jointes : toutes »).

## Règles

Le bouton **« Modifier les règles… »** ouvre une fenêtre de réglages : la liste des fournisseurs à gauche, un formulaire à droite (nom, mots du relevé, domaines des courriels, devise, portail), boutons + et − pour en ajouter ou en retirer. Le champ **« Essayer »** indique quel fournisseur reconnaît une ligne du relevé collée. L'onglet **« Réglages généraux »** règle la fenêtre de dates, le taux de change accepté et le filtrage des courriels. Rien à écrire à la main.

En coulisse, tout est enregistré dans `~/Library/Application Support/ComptaFactures/regles.json` (lien « Ouvrir le fichier JSON… » pour les utilisateurs avancés). Ce fichier est **interchangeable avec celui de la version Windows** : mêmes clés, même format. Le dossier `Ressources/` en contient un exemple. Pour chaque fournisseur :

| Champ | Rôle |
|---|---|
| `MotifsReleve` | Mots cherchés dans la description du relevé (mots entiers) |
| `DomainesExpediteur` | Domaines des courriels de facturation |
| `Devise` | `USD` : la facture est comparée au montant CAD avec un taux entre `TauxChangeMin` et `TauxChangeMax` |
| `PortailFacturation` | Lien ouvert par double-clic si la pièce manque |
| `Ignorer` | Ligne sans pièce attendue (frais, intérêts) |

Les fournisseurs sans règle sont tout de même cherchés : montant exact et nom du commerçant dans l'expéditeur ou l'objet.

Autres réglages : `JoursAvant`/`JoursApres` (fenêtre de dates), `MotsClesFacture` (pré-filtrage des courriels), `BoitesMailExclues` (boîtes de Mail à ne pas parcourir; remplace `DossiersOutlookExclus`, ignoré s'il est présent). Les clés `UtiliserApiAws`, `ModeAws` et `ProfilAws` d'un ancien fichier ou de la version Windows sont ignorées.

## Logique de rapprochement

- **Trouvée** : montant exact au cent près, et le courriel vient du fournisseur ou mentionne le commerçant.
- **À vérifier** : montant exact sans lien avec le fournisseur, conversion USD→CAD plausible, ou courriel du fournisseur sans montant lisible.
- Une pièce ne sert qu'une fois ; les meilleures correspondances sont attribuées en premier.

## Structure

| Fichier | Contenu |
|---|---|
| `LecteurReleve.swift` | Lecture OFX/QFX/QBO et CSV |
| `SourceMail.swift` | Parcours des boîtes de Mail (AppleScript), extraction du texte des PDF (PDFKit) |
| `AppleScript.swift` | Exécution des scripts par `osascript` |
| `Rapprocheur.swift` | Appariement et enregistrement des pièces |
| `RapportExcel.swift` | Classeur de rapprochement (Office Open XML écrit directement, sans bibliothèque) |
| `Modele.swift` | Enchaînement du traitement et état de l'interface |
| `ContentView.swift`, `App.swift` | Interface SwiftUI |

## Différences avec la version Windows

- Les courriels sans PDF sont conservés en `.eml` (source MIME) plutôt qu'en `.msg`.
- Le classeur Excel est écrit directement en XML (pas de ClosedXML); il s'ouvre dans Excel et Numbers.
- Le parcours de Mail par AppleScript est plus lent que l'automatisation COM d'Outlook : compte quelques secondes par centaine de courriels dans la période.
- Pas de récupération des factures par l'API AWS : les factures AWS viennent de Mail, comme les autres.
