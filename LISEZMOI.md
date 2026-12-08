# ComptaFactures pour Mac : rapprochement du relevé de carte de crédit

Version macOS (Swift, SwiftUI) de l'application Windows ComptaFactures. Mêmes règles, même logique, même rapport; seule la source des courriels change : **Mail d'Apple** remplace Outlook.

Pour chaque dépense du relevé, l'application :

1. cherche la facture dans **Mail** (AppleScript, aucune API ni autorisation externe : les comptes déjà configurés dans Mail sont utilisés) : objet, corps, montants des pièces jointes PDF ;
2. pour **AWS**, interroge l'API Invoicing (`list-invoice-summaries`, puis `get-invoice-pdf`) au moyen de l'interface de ligne de commande AWS ;
3. classe les pièces dans `Pièces justificatives/AAAA-MM/` sous le nom `AAAA-MM-JJ_Fournisseur_Montant.pdf` (ou `.eml` si la facture est dans le corps du courriel; un `.eml` s'ouvre dans Mail) ;
4. produit `Rapprochement AAAA-MM.xlsx` : Trouvée (vert), À vérifier (jaune), Manquante (rouge), avec un lien vers chaque pièce.

Les dépenses manquantes affichent le lien du portail du fournisseur (double-clic dans la grille).

> Pourquoi pas iPhone ou iPad ? Sur iOS, aucune application tierce ne peut lire la boîte de Mail : Apple n'offre aucune interface pour cela. La seule voie serait IMAP avec les identifiants du compte, ce que l'application Windows évitait justement. L'équivalent fidèle est donc une application Mac.

## Compilation

Prérequis : macOS 13 ou plus récent, Xcode 15+ (ou les outils en ligne de commande Xcode).

```
./construire.sh
open ComptaFactures.app
```

Le script compile avec `swift build`, assemble `ComptaFactures.app` et le signe de façon ad hoc. La signature est nécessaire pour que macOS rattache l'autorisation « Automatisation » à l'application. On peut aussi ouvrir le dossier dans Xcode (Fichier > Ouvrir, choisir `Package.swift`) et lancer la cible `ComptaFactures`.

## Préparation (une seule fois)

**Relevé BNC.** Dans Banque Nationale en ligne, exporte les transactions de la carte au format **OFX ou QFX** (le plus fiable). À défaut, le CSV fonctionne aussi : l'application repère elle-même les colonnes date, description et débit ou montant.

**Twilio.** Dans la console, sous Billing, active l'envoi mensuel de la facture PDF par courriel. Les factures arriveront alors dans Mail et seront trouvées automatiquement.

**AWS.** Deux façons d'accéder aux factures, au choix dans l'application :

1. **Clés IAM** (par défaut, rien à installer) : saisis l'identifiant de clé d'accès (`AKIA…`) et la clé secrète d'un utilisateur IAM du compte concerné (par exemple le compte utilisé pour Bedrock). Les appels à l'API Invoicing sont signés directement par l'application (Signature V4); les clés sont conservées dans le trousseau macOS, jamais dans `regles.json`. Un jeton de session n'est nécessaire que pour des identifiants temporaires.
2. **Ligne de commande `aws`** : `brew install awscli`, puis `aws configure --profile comptabilite` et inscris le profil dans l'application.

Dans les deux cas, l'utilisateur IAM n'a besoin d'aucun accès à la console ni à d'autres services : seule cette politique en lecture suffit.

```json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Action": ["invoicing:ListInvoiceSummaries", "invoicing:GetInvoicePDF"],
    "Resource": "*"
  }]
}
```

Si l'utilisateur IAM a été créé avec une politique limitée à Bedrock, ajoute-lui cette politique. Deux points à vérifier dans la console IAM : l'option « Activer l'accès IAM » doit être cochée dans le compte (Compte > Accès IAM aux informations de facturation), sinon les appels de facturation sont refusés même avec la bonne politique; et les factures appartiennent au **compte payeur** : si le compte Bedrock est membre d'une organisation AWS, les clés doivent venir du compte de gestion.

**Mail.** Mail doit être ouvert (ou au moins installé : AppleScript le lance). Au premier rapprochement, macOS demande « ComptaFactures souhaite contrôler Mail » : accepte. Si tu as refusé, réactive-la dans Réglages Système > Confidentialité et sécurité > Automatisation > ComptaFactures > Mail.

Les courriels doivent être téléchargés localement pour que leur contenu et leurs pièces jointes soient lisibles (Mail > Réglages > Comptes > Réglages de la boîte > « Télécharger les pièces jointes : toutes »).

## Règles (`regles.json`)

Le fichier est dans `~/Library/Application Support/ComptaFactures/regles.json` (bouton « Modifier les règles… »). Il est **interchangeable avec celui de la version Windows** : mêmes clés, même format. Le dossier `Ressources/` en contient un exemple. Pour chaque fournisseur :

| Champ | Rôle |
|---|---|
| `MotifsReleve` | Mots cherchés dans la description du relevé (mots entiers) |
| `DomainesExpediteur` | Domaines des courriels de facturation |
| `Devise` | `USD` : la facture est comparée au montant CAD avec un taux entre `TauxChangeMin` et `TauxChangeMax` |
| `PortailFacturation` | Lien ouvert par double-clic si la pièce manque |
| `UtiliserApiAws` | Récupérer par l'API AWS |
| `Ignorer` | Ligne sans pièce attendue (frais, intérêts) |

Les fournisseurs sans règle sont tout de même cherchés : montant exact et nom du commerçant dans l'expéditeur ou l'objet.

Autres réglages : `JoursAvant`/`JoursApres` (fenêtre de dates), `MotsClesFacture` (pré-filtrage des courriels), `BoitesMailExclues` (boîtes de Mail à ne pas parcourir; remplace `DossiersOutlookExclus`, ignoré s'il est présent), `ModeAws` (`ClesIam` ou `LigneDeCommande`).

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
| `SourceAws.swift` | API AWS Invoicing (liste des factures, PDF) |
| `ClientAws.swift` | Accès AWS par clés IAM (Signature V4) ou par la ligne de commande; trousseau |
| `Rapprocheur.swift` | Appariement et enregistrement des pièces |
| `RapportExcel.swift` | Classeur de rapprochement (Office Open XML écrit directement, sans bibliothèque) |
| `Modele.swift` | Enchaînement du traitement et état de l'interface |
| `ContentView.swift`, `App.swift` | Interface SwiftUI |

## Différences avec la version Windows

- Les courriels sans PDF sont conservés en `.eml` (source MIME) plutôt qu'en `.msg`.
- Le classeur Excel est écrit directement en XML (pas de ClosedXML); il s'ouvre dans Excel et Numbers.
- Le parcours de Mail par AppleScript est plus lent que l'automatisation COM d'Outlook : compte quelques secondes par centaine de courriels dans la période.
