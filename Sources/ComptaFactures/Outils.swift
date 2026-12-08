import Foundation

enum Outils {
    // 1 234,56 | 1,234.56 | 1234.56 | 1 234.56 (espaces normales, insécables ou fines)
    private static let regexMontant = try! NSRegularExpression(
        pattern: "(?<![\\d.,])(\\d{1,3}(?:[ \u{00A0}\u{202F},.]\\d{3})+|\\d+)[.,](\\d{2})(?![\\d])")
    private static let regexUsd = try! NSRegularExpression(pattern: "\\b(USD|US\\s?\\$|U\\.S\\.)", options: .caseInsensitive)
    private static let regexCad = try! NSRegularExpression(pattern: "(\\bCAD\\b|\\bCA\\s?\\$|\\bC\\$|\\$\\s?CA\\b)", options: .caseInsensitive)
    private static let regexSeparateursMilliers = try! NSRegularExpression(pattern: "[ \u{00A0}\u{202F},.]")

    private static func plage(_ s: String) -> NSRange { NSRange(s.startIndex..., in: s) }

    /// Extrait tous les montants à deux décimales d'un texte.
    static func extraireMontants(_ texte: String?, deviseParDefaut: String? = nil) -> [MontantDevise] {
        guard let texte, !texte.isEmpty else { return [] }
        var resultat: [MontantDevise] = []

        var devise = deviseParDefaut
        let usd = regexUsd.firstMatch(in: texte, range: plage(texte)) != nil
        let cad = regexCad.firstMatch(in: texte, range: plage(texte)) != nil
        if usd && !cad { devise = "USD" } else if cad && !usd { devise = "CAD" }

        var vus = Set<Decimal>()
        let ns = texte as NSString
        for m in regexMontant.matches(in: texte, range: plage(texte)) {
            let entierBrut = ns.substring(with: m.range(at: 1))
            let entier = regexSeparateursMilliers.stringByReplacingMatches(in: entierBrut, range: plage(entierBrut), withTemplate: "")
            let decimales = ns.substring(with: m.range(at: 2))
            guard let v = Decimal(string: entier + "." + decimales, locale: nil) else { continue }
            if v <= 0 || v > 1_000_000 { continue }
            if vus.insert(v).inserted { resultat.append(MontantDevise(valeur: v, devise: devise)) }
        }
        return resultat
    }

    /// Convertit un montant écrit en format québécois, canadien anglais ou américain.
    static func lireMontant(_ brut: String?) -> Decimal? {
        guard let brut else { return nil }
        var s = brut.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        s = s.replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: "\u{202F}", with: "")
        var negatif = false
        if s.hasPrefix("(") && s.hasSuffix(")") { negatif = true; s = String(s.dropFirst().dropLast()) }
        if s.hasSuffix("-") { negatif = true; s = String(s.dropLast()) }
        if s.hasPrefix("-") { negatif.toggle(); s = String(s.dropFirst()) }
        if s.isEmpty { return nil }

        let posVirgule = s.lastIndex(of: ","), posPoint = s.lastIndex(of: ".")
        if let pv = posVirgule, let pp = posPoint {
            // Le dernier séparateur est le séparateur décimal.
            if pv > pp { s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
            else { s = s.replacingOccurrences(of: ",", with: "") }
        } else if let pv = posVirgule {
            // « 1,234 » (milliers) vs « 12,34 » (décimales)
            let chiffresApres = s.distance(from: s.index(after: pv), to: s.endIndex)
            s = chiffresApres == 3 ? s.replacingOccurrences(of: ",", with: "") : s.replacingOccurrences(of: ",", with: ".")
        }

        guard s.allSatisfy({ $0.isNumber || $0 == "." }), let v = Decimal(string: s, locale: nil) else { return nil }
        return negatif ? -v : v
    }

    private static let formatsDate = [
        "yyyy-MM-dd", "yyyy/MM/dd", "yyyyMMdd", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss",
        "dd/MM/yyyy", "d/M/yyyy", "dd-MM-yyyy", "d MMM yyyy", "d MMMM yyyy", "dd MMM yyyy", "MM/dd/yyyy"
    ]

    private static let formateursDate: [DateFormatter] = {
        var liste: [DateFormatter] = []
        for locale in [Locale(identifier: "en_US_POSIX"), Locale(identifier: "fr_CA")] {
            for f in formatsDate {
                let df = DateFormatter()
                df.locale = locale
                df.timeZone = .current
                df.dateFormat = f
                df.isLenient = false
                liste.append(df)
            }
        }
        return liste
    }()

    static func lireDate(_ brut: String?) -> Date? {
        guard let brut else { return nil }
        let s = brut.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        if s.isEmpty { return nil }
        for df in formateursDate {
            if let d = df.date(from: s) { return d }
        }
        return nil
    }

    static func dateDepuisAAAAMMJJ(_ s: String) -> Date? {
        guard s.count >= 8, let a = Int(s.prefix(4)), let m = Int(s.dropFirst(4).prefix(2)), let j = Int(s.dropFirst(6).prefix(2)) else { return nil }
        var comp = DateComponents()
        comp.year = a; comp.month = m; comp.day = j
        return Calendar.current.date(from: comp)
    }

    private static let motsVides: Set<String> = [
        "MONTREAL", "LAVAL", "QUEBEC", "CANADA", "INC", "LTD", "LTEE", "LLC", "CORP", "THE", "WWW", "HTTP", "HTTPS",
        "COM", "NET", "ORG", "ACHAT", "PURCHASE", "PAIEMENT", "PAYMENT", "SERVICES", "SERVICE", "ONLINE", "BILL", "STORE",
        "AMAZON", "USA", "USD", "CAD", "WASHINGTON", "SEATTLE", "SAN", "FRANCISCO", "NEW", "YORK", "DUBLIN", "TORONTO"
    ]

    /// Mots distinctifs du libellé du commerçant (ex. « ZOOM », « GITHUB »).
    static func jetonsMarchand(_ description: String) -> [String] {
        var vus = Set<String>()
        var res: [String] = []
        let jetons = description.split { !($0.isLetter || $0.isNumber) }.map(String.init)
        for j in jetons where j.count >= 4 && !j.allSatisfy({ $0.isNumber }) && !motsVides.contains(j.uppercased()) {
            let bas = j.lowercased()
            if vus.insert(bas).inserted { res.append(bas) }
        }
        return res
    }

    static func premierJeton(_ description: String) -> String {
        let jetons = jetonsMarchand(description)
        return jetons.first?.capitalized(with: Locale(identifier: "fr_CA")) ?? "Inconnu"
    }

    /// Nom de fichier sûr : lettres, chiffres, espaces, point, tiret et soulignement seulement.
    static func nomFichierSur(_ nom: String) -> String {
        var sb = ""
        for c in nom.precomposedStringWithCanonicalMapping {
            sb.append(c.isLetter || c.isNumber || c == " " || c == "." || c == "-" || c == "_" ? c : "_")
        }
        var r = sb.replacingOccurrences(of: "_+", with: "_", options: .regularExpression)
        r = r.trimmingCharacters(in: CharacterSet(charactersIn: " _."))
        if r.isEmpty { return "piece" }
        return r.count > 80 ? String(r.prefix(80)) : r
    }

    /// Ajoute un suffixe _2, _3… si le fichier existe déjà.
    static func cheminUnique(_ dossier: String, _ nomBase: String, _ ext: String) -> String {
        var chemin = (dossier as NSString).appendingPathComponent(nomBase + ext)
        var i = 2
        while FileManager.default.fileExists(atPath: chemin) {
            chemin = (dossier as NSString).appendingPathComponent("\(nomBase)_\(i)" + ext)
            i += 1
        }
        return chemin
    }

    // MARK: Formatage

    static let formateurJour: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    static let formateurMois: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM"
        return df
    }()

    static func jour(_ d: Date) -> String { formateurJour.string(from: d) }
    static func mois(_ d: Date) -> String { formateurMois.string(from: d) }

    /// Montant à deux décimales, point décimal (ex. « 1234.56 »).
    static func deuxDecimales(_ d: Decimal) -> String {
        var v = d
        var arrondi = Decimal()
        NSDecimalRound(&arrondi, &v, 2, .bankers)
        let s = NSDecimalNumber(decimal: arrondi).stringValue
        if let p = s.firstIndex(of: ".") {
            let dec = s.distance(from: s.index(after: p), to: s.endIndex)
            return dec >= 2 ? s : s + String(repeating: "0", count: 2 - dec)
        }
        return s + ".00"
    }

    static func quatreDecimales(_ d: Decimal) -> String {
        var v = d
        var arrondi = Decimal()
        NSDecimalRound(&arrondi, &v, 4, .bankers)
        return NSDecimalNumber(decimal: arrondi).stringValue
    }

    static func arrondi2(_ d: Decimal) -> Decimal {
        var v = d
        var r = Decimal()
        NSDecimalRound(&r, &v, 2, .bankers)
        return r
    }

    /// Nombre de jours civils entre deux dates (b − a).
    static func joursEntre(_ a: Date, _ b: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: a), to: cal.startOfDay(for: b)).day ?? 0
    }

    static func ajouterJours(_ d: Date, _ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: n, to: d)! }
    static func ajouterMois(_ d: Date, _ n: Int) -> Date { Calendar.current.date(byAdding: .month, value: n, to: d)! }
}
