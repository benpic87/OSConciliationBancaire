import Foundation

/// Associe chaque dépense du relevé à la meilleure pièce justificative disponible.
enum Rapprocheur {
    private struct Paire {
        let t: Transaction
        let c: Candidat
        let score: Int
        let statut: StatutRapprochement
        let note: String
    }

    static func rapprocher(_ transactions: [Transaction], _ candidats: [Candidat], _ cfg: Configuration) {
        for t in transactions {
            t.regle = cfg.trouverRegle(t.description)
            if t.regle?.ignorer == true {
                t.statut = .ignoree
                t.detail = "Aucune pièce attendue."
            }
        }

        // On calcule toutes les paires possibles, puis on attribue les meilleures en premier,
        // pour qu'une même pièce ne serve jamais deux fois.
        var paires: [Paire] = []
        for t in transactions where t.statut != .ignoree {
            let jetons = Outils.jetonsMarchand(t.description)
            for c in candidats {
                let ecart = Outils.joursEntre(t.date, c.date)
                if ecart < -cfg.joursAvant || ecart > cfg.joursApres { continue }

                let fournisseur = t.regle.map { $0.nom == c.source || $0.expediteurCorrespond(c.expediteur) } ?? false
                let nomCite = !fournisseur && jetons.contains {
                    c.expediteur.range(of: $0, options: .caseInsensitive) != nil
                        || c.objet.range(of: $0, options: .caseInsensitive) != nil
                }
                // Une facture d'API d'un autre fournisseur n'est jamais candidate.
                if c.source != "Courriel" && !fournisseur { continue }

                let (pointsMontant, noteMontant) = comparerMontants(t, c, cfg)
                var note = noteMontant
                let lien = fournisseur || nomCite

                let statut: StatutRapprochement
                if pointsMontant == 100 && lien { statut = .trouvee }
                else if pointsMontant == 100 { statut = .probable; note += " — expéditeur non reconnu" }
                else if pointsMontant == 60 && lien { statut = .probable }
                else if pointsMontant == 0 && fournisseur && c.montants.isEmpty {
                    statut = .probable; note = "Courriel du fournisseur sans montant lisible"
                }
                else { continue }

                let score = pointsMontant + (fournisseur ? 40 : nomCite ? 25 : 0) - abs(ecart) * 2
                paires.append(Paire(t: t, c: c, score: score, statut: statut, note: note))
            }
        }

        var utilises = Set<String>()
        let triees = paires.sorted {
            if $0.statut != $1.statut { return $0.statut > $1.statut }
            return $0.score > $1.score
        }
        for p in triees {
            if p.t.statut != .manquante || utilises.contains(p.c.reference) { continue }
            utilises.insert(p.c.reference)
            p.t.statut = p.statut
            p.t.score = p.score
            p.t.source = p.c.source == "Courriel" ? "Courriel (\(p.c.expediteur))" : "API \(p.c.source)"
            p.t.detail = "\(p.c.objet) — \(Outils.jour(p.c.date)) — \(p.note)"
                .trimmingCharacters(in: CharacterSet(charactersIn: " —"))
            p.t.cheminPiece = p.c.reference // provisoire : remplacé par le chemin du fichier à l'enregistrement
        }

        for t in transactions where t.statut == .manquante {
            if let url = t.regle?.portailFacturation {
                t.detail = "À télécharger dans le portail : \(url)"
            } else {
                t.detail = "Aucune pièce trouvée dans Mail."
            }
        }
    }

    private static func comparerMontants(_ t: Transaction, _ c: Candidat, _ cfg: Configuration) -> (Int, String) {
        var meilleur = 0
        var note = ""
        for m in c.montants {
            if abs(m.valeur - t.montant) <= Decimal(string: "0.01")! {
                let devise = m.devise.map { " " + $0 } ?? ""
                return (100, "montant exact \(Outils.deuxDecimales(m.valeur))\(devise)")
            }

            let usd = m.devise == "USD" || (m.devise == nil && t.regle?.devise == "USD")
            if usd && m.valeur > 0 {
                let taux = t.montant / m.valeur
                if taux >= cfg.tauxChangeMin && taux <= cfg.tauxChangeMax && meilleur < 60 {
                    meilleur = 60
                    note = "\(Outils.deuxDecimales(m.valeur)) USD × \(Outils.quatreDecimales(taux)) = \(Outils.deuxDecimales(t.montant)) CAD"
                }
            }
        }
        return (meilleur, note)
    }

    /// Enregistre les pièces retenues et remplace la référence par le chemin du fichier.
    static func enregistrerPieces(_ transactions: [Transaction], _ candidats: [Candidat], dossier: String, journal: (String) -> Void) {
        var parRef: [String: Candidat] = [:]
        for c in candidats where parRef[c.reference] == nil { parRef[c.reference] = c }

        for t in transactions {
            guard let ref = t.cheminPiece, let c = parRef[ref] else { continue }
            let nomBase = Outils.nomFichierSur("\(Outils.jour(t.date))_\(t.fournisseur)_\(Outils.deuxDecimales(t.montant))")
            do {
                t.cheminPiece = try c.enregistrer?(dossier, nomBase)
            } catch {
                t.cheminPiece = nil
                t.detail += " (enregistrement impossible : \(error.localizedDescription))"
                journal("Pièce non enregistrée pour \(t.description) : \(error.localizedDescription)")
            }
        }
    }
}
