import Foundation

enum StatutRapprochement: Int, Comparable {
    case manquante = 0
    case probable = 1
    case trouvee = 2
    case ignoree = 3

    static func < (a: StatutRapprochement, b: StatutRapprochement) -> Bool { a.rawValue < b.rawValue }

    var libelle: String {
        switch self {
        case .trouvee: return "Trouvée"
        case .probable: return "À vérifier"
        case .manquante: return "Manquante"
        case .ignoree: return "Sans objet"
        }
    }
}

/// Une ligne de dépense du relevé de carte de crédit.
final class Transaction: Identifiable {
    let id = UUID()
    let date: Date
    let description: String
    /// Montant de la dépense, toujours positif, dans la devise du relevé (CAD).
    let montant: Decimal

    var regle: RegleFournisseur?
    var fournisseur: String { regle?.nom ?? Outils.premierJeton(description) }

    var statut: StatutRapprochement = .manquante
    var source = ""
    var cheminPiece: String?
    var detail = ""
    var score = 0

    init(date: Date, description: String, montant: Decimal) {
        self.date = date
        self.description = description
        self.montant = montant
    }
}

struct MontantDevise: Equatable {
    let valeur: Decimal
    let devise: String?
}

/// Une pièce justificative potentielle (courriel ou facture obtenue par API).
final class Candidat {
    /// Identifiant unique : une pièce ne sert qu'une seule fois.
    let reference: String
    /// « Courriel » ou nom du fournisseur pour une API (ex. « AWS »).
    let source: String
    let date: Date
    let expediteur: String
    let objet: String
    let montants: [MontantDevise]

    /// Enregistre la pièce dans le dossier donné, sous le nom de base donné (sans extension).
    /// Retourne le chemin complet du fichier enregistré, ou nil en cas d'échec.
    let enregistrer: ((String, String) throws -> String?)?

    init(reference: String, source: String, date: Date, expediteur: String, objet: String,
         montants: [MontantDevise], enregistrer: ((String, String) throws -> String?)?) {
        self.reference = reference
        self.source = source
        self.date = date
        self.expediteur = expediteur
        self.objet = objet
        self.montants = montants
        self.enregistrer = enregistrer
    }
}

struct ErreurApplication: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
