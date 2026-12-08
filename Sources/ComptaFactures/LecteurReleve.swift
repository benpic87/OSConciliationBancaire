import Foundation

/// Lit le relevé exporté de Banque Nationale en ligne : OFX/QFX/QBO (recommandé) ou CSV.
/// Ne retourne que les dépenses (achats); les paiements et remboursements sont écartés.
enum LecteurReleve {
    static func lire(_ chemin: String, journal: (String) -> Void) throws -> [Transaction] {
        let ext = (chemin as NSString).pathExtension.lowercased()
        var liste = ["ofx", "qfx", "qbo"].contains(ext) ? try lireOfx(chemin, journal: journal) : try lireCsv(chemin, journal: journal)
        liste.sort { $0.date < $1.date }
        if let premier = liste.first, let dernier = liste.last {
            journal("Relevé : \(liste.count) dépense(s) lue(s), du \(Outils.jour(premier.date)) au \(Outils.jour(dernier.date)).")
        } else {
            journal("Relevé : aucune dépense trouvée.")
        }
        return liste
    }

    // MARK: OFX

    private static func lireOfx(_ chemin: String, journal: (String) -> Void) throws -> [Transaction] {
        let octets = try Data(contentsOf: URL(fileURLWithPath: chemin))
        var texte = String(data: octets, encoding: .isoLatin1) ?? ""
        let indiqueUtf8 = texte.range(of: "encoding=\"UTF-8\"", options: .caseInsensitive) != nil
            || texte.range(of: "CHARSET:UTF-8", options: .caseInsensitive) != nil
            || texte.range(of: "CHARSET:65001", options: .caseInsensitive) != nil
        if indiqueUtf8, let utf8 = String(data: octets, encoding: .utf8) { texte = utf8 }

        var liste: [Transaction] = []
        var credits = 0
        // L'OFX 1.x (SGML) ne ferme pas toujours les balises : on découpe sur <STMTTRN>.
        let blocs = texte.components(separatedBy: "<STMTTRN>").dropFirst()
        for bloc in blocs {
            var corps = bloc
            if let fin = corps.range(of: "</STMTTRN>", options: .caseInsensitive) { corps = String(corps[..<fin.lowerBound]) }
            if let fin = corps.range(of: "</BANKTRANLIST>", options: .caseInsensitive) { corps = String(corps[..<fin.lowerBound]) }

            let type = champ(corps, "TRNTYPE").uppercased()
            let dt = champ(corps, "DTPOSTED")
            guard dt.count >= 8, let date = Outils.dateDepuisAAAAMMJJ(String(dt.prefix(8))) else { continue }
            guard let montant = Outils.lireMontant(champ(corps, "TRNAMT")) else { continue }

            let depense = type == "DEBIT" || (type != "CREDIT" && montant < 0)
            if !depense { credits += 1; continue }

            let nom = champ(corps, "NAME"), memo = champ(corps, "MEMO")
            let description = memo.isEmpty || memo == nom ? nom : "\(nom) \(memo)"
            liste.append(Transaction(date: date, description: decoderHtml(description), montant: abs(montant)))
        }
        if credits > 0 { journal("Relevé : \(credits) crédit(s) (paiements, remboursements) écarté(s).") }
        return liste
    }

    private static func champ(_ bloc: String, _ nom: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<\(nom)>([^<\\r\\n]*)", options: .caseInsensitive),
              let m = regex.firstMatch(in: bloc, range: NSRange(bloc.startIndex..., in: bloc)),
              let r = Range(m.range(at: 1), in: bloc) else { return "" }
        return bloc[r].trimmingCharacters(in: .whitespaces)
    }

    private static func decoderHtml(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    // MARK: CSV

    private static func lireCsv(_ chemin: String, journal: (String) -> Void) throws -> [Transaction] {
        let octets = try Data(contentsOf: URL(fileURLWithPath: chemin))
        // Fichiers Excel en Windows-1252 si le contenu n'est pas de l'UTF-8 valide.
        let texte = String(data: octets, encoding: .utf8) ?? String(data: octets, encoding: .windowsCP1252) ?? ""
        let lignes = texte.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let idxEntete = lignes.firstIndex(where: { $0.range(of: "date", options: .caseInsensitive) != nil }) else {
            throw ErreurApplication("Ligne d'en-tête introuvable dans le CSV (aucune colonne « Date »).")
        }

        let entete = lignes[idxEntete]
        let candidats: [Character] = [";", ",", "\t"]
        let separateur = candidats.max { a, b in entete.filter { $0 == a }.count < entete.filter { $0 == b }.count }!
        let cols = decouper(entete, separateur).map(normaliser)

        let iDate = chercher(cols, "date de transaction", "transaction date", "date")
        let iDesc = chercher(cols, "description", "libelle", "marchand", "merchant", "detail", "commercant")
        let iDebit = chercher(cols, "debit", "retrait")
        let iCredit = chercher(cols, "credit", "depot")
        let iMontant = chercher(cols, "montant", "amount")
        guard iDate >= 0, iDesc >= 0, iDebit >= 0 || iMontant >= 0 else {
            throw ErreurApplication("Colonnes non reconnues dans le CSV : \(entete)")
        }
        let nomSep = separateur == "\t" ? "tabulation" : String(separateur)
        let colMontant = iDebit >= 0 ? "débit=" + cols[iDebit] : "montant=" + cols[iMontant]
        journal("CSV : séparateur « \(nomSep) », colonnes date=\(cols[iDate]), description=\(cols[iDesc]), \(colMontant)")

        struct Brute { let date: Date; let desc: String; let debit: Decimal; let credit: Decimal; let montant: Decimal }
        var brutes: [Brute] = []
        for ligne in lignes.dropFirst(idxEntete + 1) {
            let c = decouper(ligne, separateur)
            func cellule(_ i: Int) -> String { i >= 0 && i < c.count ? c[i] : "" }
            guard let date = Outils.lireDate(cellule(iDate)) else { continue }
            brutes.append(Brute(date: date,
                                desc: cellule(iDesc).trimmingCharacters(in: .whitespaces),
                                debit: Outils.lireMontant(cellule(iDebit)) ?? 0,
                                credit: Outils.lireMontant(cellule(iCredit)) ?? 0,
                                montant: Outils.lireMontant(cellule(iMontant)) ?? 0))
        }

        var liste: [Transaction] = []
        if iDebit >= 0 {
            for b in brutes where b.debit != 0 {
                liste.append(Transaction(date: b.date, description: b.desc, montant: abs(b.debit)))
            }
        } else {
            // Une seule colonne de montant : le signe majoritaire est celui des achats.
            let negatifs = brutes.filter { $0.montant < 0 }.count, positifs = brutes.filter { $0.montant > 0 }.count
            let achatsNegatifs = negatifs >= positifs
            for b in brutes where (achatsNegatifs ? b.montant < 0 : b.montant > 0) {
                liste.append(Transaction(date: b.date, description: b.desc, montant: abs(b.montant)))
            }
            journal("CSV : les achats sont les montants \(achatsNegatifs ? "négatifs" : "positifs"); \(brutes.count - liste.count) autre(s) ligne(s) écartée(s).")
        }
        return liste
    }

    private static func normaliser(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
    }

    private static func chercher(_ cols: [String], _ noms: String...) -> Int {
        for n in noms { if let i = cols.firstIndex(of: n) { return i } }
        for n in noms { if let i = cols.firstIndex(where: { $0.contains(n) }) { return i } }
        return -1
    }

    private static func decouper(_ ligne: String, _ sep: Character) -> [String] {
        var res: [String] = []
        var sb = ""
        var guillemets = false
        var it = ligne.makeIterator()
        var suivant = it.next()
        while let ch = suivant {
            let apres = it.next()
            if ch == "\"" {
                if guillemets && apres == "\"" {
                    sb.append("\"")
                    suivant = it.next()
                    continue
                }
                guillemets.toggle()
            } else if ch == sep && !guillemets {
                res.append(sb); sb = ""
            } else {
                sb.append(ch)
            }
            suivant = apres
        }
        res.append(sb)
        return res
    }
}
