import Foundation
import PDFKit

/// Parcourt les courriels de l'application Mail d'Apple (AppleScript).
/// Aucune autorisation d'API n'est nécessaire : l'application utilise les comptes déjà configurés dans Mail.
final class SourceMail {
    private let cfg: Configuration
    private let journal: (String) -> Void
    private let dossierTemp: String
    private var analyses = 0

    /// Une boîte aux lettres : compte (vide pour « Sur mon Mac ») et chemin (« Parent/Enfant »).
    struct Boite {
        let compte: String
        let chemin: String
        var nom: String { (chemin as NSString).lastPathComponent }

        /// Référence AppleScript de la boîte.
        var reference: String {
            compte.isEmpty
                ? "mailbox \(AppleScript.litteral(chemin))"
                : "mailbox \(AppleScript.litteral(chemin)) of account \(AppleScript.litteral(compte))"
        }
        var libelle: String { compte.isEmpty ? "Sur mon Mac/\(chemin)" : "\(compte)/\(chemin)" }
    }

    init(cfg: Configuration, journal: @escaping (String) -> Void, dossierTemp: String) {
        self.cfg = cfg
        self.journal = journal
        self.dossierTemp = dossierTemp
    }

    func collecter(debut: Date, fin: Date) throws -> [Candidat] {
        var res: [Candidat] = []
        let boites = try listerBoites()
        let retenues = boites.filter { b in !cfg.boitesMailExclues.contains { $0.compare(b.nom, options: .caseInsensitive) == .orderedSame } }
        journal("Mail : \(boites.count) boîte(s), \(retenues.count) à parcourir.")

        for boite in retenues {
            do {
                try analyserBoite(boite, debut: debut, fin: fin, res: &res)
            } catch {
                journal("Mail : « \(boite.libelle) » ignorée (\(error.localizedDescription)).")
            }
        }
        journal("Mail : \(analyses) courriel(s) analysé(s), \(res.count) pièce(s) potentielle(s).")
        return res
    }

    // MARK: Boîtes aux lettres

    private func listerBoites() throws -> [Boite] {
        let script = """
        on cheminBoite(mb)
            tell application "Mail"
                set n to name of mb
                try
                    set c to container of mb
                    if class of c is mailbox then return (my cheminBoite(c)) & "/" & n
                end try
                return n
            end tell
        end cheminBoite

        on ajouter(mb, compte, sortie)
            set US to (character id 31)
            set RS to (character id 30)
            set sortie to sortie & compte & US & (my cheminBoite(mb)) & RS
            tell application "Mail"
                repeat with sous in (mailboxes of mb)
                    set sortie to my ajouter(sous, compte, sortie)
                end repeat
            end tell
            return sortie
        end ajouter

        on run
            set sortie to ""
            tell application "Mail"
                repeat with cpt in accounts
                    set nomCompte to name of cpt
                    repeat with mb in (mailboxes of cpt)
                        set sortie to my ajouter(mb, nomCompte, sortie)
                    end repeat
                end repeat
                repeat with mb in (mailboxes)
                    try
                        if (account of mb) is missing value then set sortie to my ajouter(mb, "", sortie)
                    on error
                        set sortie to my ajouter(mb, "", sortie)
                    end try
                end repeat
            end tell
            return sortie
        end run
        """
        let sortie = try AppleScript.executer(script)
        var boites: [Boite] = []
        var vus = Set<String>()
        for enr in sortie.split(separator: AppleScript.RS) {
            let champs = enr.split(separator: AppleScript.US, omittingEmptySubsequences: false).map(String.init)
            guard champs.count >= 2, !champs[1].isEmpty else { continue }
            let b = Boite(compte: champs[0], chemin: champs[1])
            if vus.insert(b.libelle).inserted { boites.append(b) }
        }
        return boites
    }

    // MARK: Courriels

    private func analyserBoite(_ boite: Boite, debut: Date, fin: Date, res: inout [Candidat]) throws {
        let script = """
        on run
            set US to (character id 31)
            set RS to (character id 30)
            set GS to (character id 29)
            \(AppleScript.declarationDate("d1", debut, finDeJournee: false))
            \(AppleScript.declarationDate("d2", fin, finDeJournee: true))
            set sortie to ""
            tell application "Mail"
                set mb to \(boite.reference)
                set msgs to (messages of mb whose date received is greater than or equal to d1 and date received is less than or equal to d2)
                repeat with m in msgs
                    try
                        set dr to date received of m
                        set pjs to ""
                        try
                            repeat with pj in (mail attachments of m)
                                set pjs to pjs & (name of pj) & GS
                            end repeat
                        end try
                        set corps to ""
                        try
                            set corps to (content of m) as text
                            if (length of corps) > 30000 then set corps to text 1 thru 30000 of corps
                        end try
                        set sortie to sortie & (id of m) & US & (year of dr) & US & ((month of dr) as integer) & US & (day of dr) & US & (sender of m) & US & (subject of m) & US & pjs & US & corps & RS
                    end try
                end repeat
            end tell
            return sortie
        end run
        """
        let sortie = try AppleScript.executer(script)
        let enregistrements = sortie.split(separator: AppleScript.RS)
        if enregistrements.isEmpty { return }
        journal("Mail : « \(boite.libelle) » — \(enregistrements.count) courriel(s) dans la période.")

        for enr in enregistrements {
            let champs = enr.split(separator: AppleScript.US, omittingEmptySubsequences: false).map(String.init)
            guard champs.count >= 8, let id = Int(champs[0]),
                  let annee = Int(champs[1]), let mois = Int(champs[2]), let jour = Int(champs[3]) else { continue }
            var comp = DateComponents()
            comp.year = annee; comp.month = mois; comp.day = jour
            guard let recu = Calendar.current.date(from: comp) else { continue }
            let nomsPdf = champs[6].split(separator: AppleScript.GS).map(String.init)
                .filter { $0.lowercased().hasSuffix(".pdf") }
            analyserCourriel(boite: boite, id: id, recu: recu, expediteurBrut: champs[4], objet: champs[5],
                             nomsPdf: nomsPdf, corps: champs[7], res: &res)
        }
    }

    private func analyserCourriel(boite: Boite, id: Int, recu: Date, expediteurBrut: String, objet: String,
                                  nomsPdf: [String], corps: String, res: inout [Candidat]) {
        analyses += 1
        let expediteur = SourceMail.adresse(expediteurBrut)

        // Les noms des pièces jointes PDF comptent aussi comme indice (« Invoice-123.pdf »).
        let indices = objet + " " + nomsPdf.joined(separator: " ") + " " + String(corps.prefix(5000))
        let fournisseurConnu = cfg.fournisseurs.contains { !$0.ignorer && $0.expediteurCorrespond(expediteur) }
        let motCle = cfg.motsClesFacture.contains { indices.range(of: $0, options: .caseInsensitive) != nil }
        if !fournisseurConnu && !motCle { return }

        let deviseDefaut = cfg.fournisseurs.first { $0.expediteurCorrespond(expediteur) }?.devise
        var montants = Outils.extraireMontants(objet + "\n" + corps, deviseParDefaut: deviseDefaut)

        // Extraire les PDF dans le dossier temporaire et lire leur texte.
        var pdfsTemp: [String] = []
        if !nomsPdf.isEmpty {
            do {
                pdfsTemp = try enregistrerPdfTemp(boite: boite, id: id)
                for pdf in pdfsTemp {
                    for m in Outils.extraireMontants(SourceMail.textePdf(pdf), deviseParDefaut: deviseDefaut)
                    where !montants.contains(where: { $0.valeur == m.valeur }) {
                        montants.append(m)
                    }
                }
            } catch {
                journal("Mail : pièces jointes de « \(objet) » illisibles (\(error.localizedDescription)).")
            }
        }

        let reference = "courriel:\(boite.libelle):\(id)"
        res.append(Candidat(
            reference: reference, source: "Courriel", date: recu, expediteur: expediteur, objet: objet,
            montants: montants,
            enregistrer: { dossierSortie, nomBase in
                if !pdfsTemp.isEmpty {
                    var premier: String?
                    for pdf in pdfsTemp {
                        let dest = Outils.cheminUnique(dossierSortie, nomBase, ".pdf")
                        try FileManager.default.copyItem(atPath: pdf, toPath: dest)
                        if premier == nil { premier = dest }
                    }
                    return premier
                }
                // Facture dans le corps du courriel (sans PDF) : on conserve le courriel lui-même (.eml).
                let eml = Outils.cheminUnique(dossierSortie, nomBase, ".eml")
                try SourceMail.enregistrerEml(boite: boite, id: id, chemin: eml)
                return eml
            }))
    }

    /// Enregistre les pièces jointes PDF d'un courriel dans le dossier temporaire; retourne leurs chemins.
    private func enregistrerPdfTemp(boite: Boite, id: Int) throws -> [String] {
        let dossier = (dossierTemp as NSString).appendingPathComponent("\(abs(boite.libelle.hashValue))_\(id)")
        try FileManager.default.createDirectory(atPath: dossier, withIntermediateDirectories: true)
        let script = """
        on run
            set US to (character id 31)
            set RS to (character id 30)
            set sortie to ""
            tell application "Mail"
                set mb to \(boite.reference)
                set m to first message of mb whose id is \(id)
                set i to 0
                repeat with pj in (mail attachments of m)
                    set i to i + 1
                    set n to name of pj
                    if n ends with ".pdf" then
                        set chemin to \(AppleScript.litteral(dossier + "/")) & i & ".pdf"
                        try
                            save pj in (POSIX file chemin)
                            set sortie to sortie & i & US & n & RS
                        end try
                    end if
                end repeat
            end tell
            return sortie
        end run
        """
        let sortie = try AppleScript.executer(script)
        var chemins: [String] = []
        for enr in sortie.split(separator: AppleScript.RS) {
            let champs = enr.split(separator: AppleScript.US, omittingEmptySubsequences: false).map(String.init)
            guard champs.count >= 2 else { continue }
            let brut = (dossier as NSString).appendingPathComponent("\(champs[0]).pdf")
            guard FileManager.default.fileExists(atPath: brut) else { continue }
            let nomSur = Outils.nomFichierSur((champs[1] as NSString).deletingPathExtension)
            let final = Outils.cheminUnique(dossier, nomSur, ".pdf")
            try FileManager.default.moveItem(atPath: brut, toPath: final)
            chemins.append(final)
        }
        return chemins
    }

    /// Enregistre le courriel complet (source MIME) au format .eml, lisible par Mail.
    private static func enregistrerEml(boite: Boite, id: Int, chemin: String) throws {
        let script = """
        on run
            tell application "Mail"
                set mb to \(boite.reference)
                set m to first message of mb whose id is \(id)
                return source of m
            end tell
        end run
        """
        let source = try AppleScript.executer(script)
        try source.write(toFile: chemin, atomically: true, encoding: .utf8)
    }

    private static func textePdf(_ chemin: String) -> String {
        guard let doc = PDFDocument(url: URL(fileURLWithPath: chemin)) else { return "" }
        var sb = ""
        for i in 0..<doc.pageCount {
            if let page = doc.page(at: i), let texte = page.string { sb += texte + "\n" }
        }
        return sb
    }

    /// Adresse de courriel extraite de « Nom <adresse> », en minuscules.
    static func adresse(_ brut: String) -> String {
        if let r = brut.range(of: "<([^>]+)>", options: .regularExpression) {
            return String(brut[r]).dropFirst().dropLast().trimmingCharacters(in: .whitespaces).lowercased()
        }
        return brut.trimmingCharacters(in: .whitespaces).lowercased()
    }
}
