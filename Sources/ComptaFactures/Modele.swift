import AppKit
import Foundation
import SwiftUI

/// Ligne affichée dans la grille des résultats.
struct LigneResultat: Identifiable {
    let id: UUID
    let date: String
    let description: String
    let montant: String
    let fournisseur: String
    let statut: StatutRapprochement
    let source: String
    let piece: String
    let detail: String
    let cheminPiece: String?
    let portail: String?

    var couleur: Color {
        switch statut {
        case .trouvee: return Color(red: 0xC6 / 255, green: 0xEF / 255, blue: 0xCE / 255)
        case .probable: return Color(red: 0xFF / 255, green: 0xEB / 255, blue: 0x9C / 255)
        case .manquante: return Color(red: 0xFF / 255, green: 0xC7 / 255, blue: 0xCE / 255)
        case .ignoree: return Color(red: 0xED / 255, green: 0xED / 255, blue: 0xED / 255)
        }
    }
}

@MainActor
final class Modele: ObservableObject {
    @Published var cheminReleve = ""
    @Published var dossierSortie: String
    @Published var chercherMail = true
    @Published var journal = ""
    @Published var resultats: [LigneResultat] = []
    @Published var resume = ""
    @Published var enCours = false
    @Published var dossierResultat: String?
    @Published var erreur: String?
    @Published var editeurOuvert = false

    let cheminConfig: String

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ComptaFactures", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        cheminConfig = support.appendingPathComponent("regles.json").path

        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        dossierSortie = documents.appendingPathComponent("Pièces justificatives").path

        do {
            _ = try Configuration.charger(cheminConfig)
        } catch {
            ecrire("Règles illisibles (\(error.localizedDescription)) : les règles par défaut seront utilisées.")
        }
        ecrire("Règles : \(cheminConfig) (relues à chaque lancement).")
        ecrire("Double-cliquez une ligne pour ouvrir sa pièce, ou le portail du fournisseur si elle manque.")
    }

    func ecrire(_ message: String) {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        journal += "\(df.string(from: Date()))  \(message)\n"
    }

    nonisolated private func journaliser(_ message: String) {
        Task { @MainActor in self.ecrire(message) }
    }

    func lancer() {
        let releve = cheminReleve.trimmingCharacters(in: .whitespaces)
        let sortie = dossierSortie.trimmingCharacters(in: .whitespaces)
        guard FileManager.default.fileExists(atPath: releve) else { erreur = "Choisissez d'abord le fichier du relevé."; return }
        guard !sortie.isEmpty else { erreur = "Choisissez le dossier des pièces."; return }

        enCours = true
        dossierResultat = nil
        resultats = []
        resume = ""
        journal = ""

        let cheminConfig = self.cheminConfig
        let mail = chercherMail
        let journaliser = self.journaliser

        Task.detached(priority: .userInitiated) {
            do {
                let cfg = try Configuration.charger(cheminConfig)
                let (transactions, dossier, rapport) = try Traitement.executer(
                    cheminReleve: releve, sortie: sortie, mail: mail, cfg: cfg, journal: journaliser)
                let lignes = transactions.map { t in
                    LigneResultat(id: t.id, date: Outils.jour(t.date), description: t.description,
                                  montant: Outils.deuxDecimales(t.montant), fournisseur: t.fournisseur, statut: t.statut,
                                  source: t.source, piece: t.cheminPiece.map { ($0 as NSString).lastPathComponent } ?? "",
                                  detail: t.detail, cheminPiece: t.cheminPiece, portail: t.regle?.portailFacturation)
                }
                await MainActor.run {
                    self.resultats = lignes
                    self.dossierResultat = dossier
                    let trouvees = lignes.filter { $0.statut == .trouvee }.count
                    let probables = lignes.filter { $0.statut == .probable }.count
                    let manquantes = lignes.filter { $0.statut == .manquante }.count
                    self.resume = "\(trouvees) trouvée(s) · \(probables) à vérifier · \(manquantes) manquante(s)"
                    self.ecrire("Terminé. Rapport : \(rapport)")
                    self.enCours = false
                }
            } catch {
                await MainActor.run {
                    self.ecrire("ERREUR : \(error.localizedDescription)")
                    self.erreur = error.localizedDescription
                    self.enCours = false
                }
            }
        }
    }

    func ouvrirLigne(_ l: LigneResultat) {
        if let p = l.cheminPiece, FileManager.default.fileExists(atPath: p) {
            NSWorkspace.shared.open(URL(fileURLWithPath: p))
        } else if let portail = l.portail, let url = URL(string: portail) {
            NSWorkspace.shared.open(url)
        }
    }

    func ouvrirDossierResultat() {
        if let d = dossierResultat { NSWorkspace.shared.open(URL(fileURLWithPath: d)) }
    }

    func ouvrirRegles() { editeurOuvert = true }

    /// Accès avancé : le fichier regles.json dans l'éditeur de texte.
    func ouvrirFichierRegles() {
        if !FileManager.default.fileExists(atPath: cheminConfig) {
            try? Configuration.parDefaut().enregistrer(cheminConfig)
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: cheminConfig))
    }
}

/// Enchaînement complet : relevé → Mail → rapprochement → pièces → rapport.
enum Traitement {
    static func executer(cheminReleve: String, sortie: String, mail: Bool, cfg: Configuration,
                         journal: @escaping (String) -> Void) throws -> ([Transaction], String, String) {
        let transactions = try LecteurReleve.lire(cheminReleve, journal: journal)
        if transactions.isEmpty { throw ErreurApplication("Aucune dépense dans ce relevé.") }
        for t in transactions { t.regle = cfg.trouverRegle(t.description) }

        let premier = transactions.map(\.date).min()!, dernier = transactions.map(\.date).max()!
        let periode = Outils.mois(premier) == Outils.mois(dernier)
            ? Outils.mois(premier)
            : "\(Outils.jour(premier)) au \(Outils.jour(dernier))"
        let dossier = (sortie as NSString).appendingPathComponent(Outils.nomFichierSur(periode))
        try FileManager.default.createDirectory(atPath: dossier, withIntermediateDirectories: true)
        let temp = (NSTemporaryDirectory() as NSString).appendingPathComponent("ComptaFactures/" + UUID().uuidString)
        try FileManager.default.createDirectory(atPath: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: temp) }

        var candidats: [Candidat] = []
        if mail {
            let src = SourceMail(cfg: cfg, journal: journal, dossierTemp: temp)
            candidats += try src.collecter(debut: Outils.ajouterJours(premier, -cfg.joursAvant),
                                           fin: Outils.ajouterJours(dernier, cfg.joursApres + 1))
        }

        Rapprocheur.rapprocher(transactions, candidats, cfg)
        Rapprocheur.enregistrerPieces(transactions, candidats, dossier: dossier, journal: journal)
        let rapport = try RapportExcel.produire(transactions, dossier: dossier, nomPeriode: periode)
        return (transactions, dossier, rapport)
    }
}
