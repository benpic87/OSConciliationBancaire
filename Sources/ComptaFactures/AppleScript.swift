import Foundation

/// Exécution d'AppleScript par `osascript`, hors du fil principal.
/// L'autorisation « Automatisation » (Mail) est demandée par macOS au premier appel;
/// elle est rattachée à l'application grâce à la clé NSAppleEventsUsageDescription du paquet.
enum AppleScript {
    /// Séparateurs de champs et d'enregistrements utilisés dans les sorties des scripts.
    static let US: Character = "\u{1F}" // champ
    static let RS: Character = "\u{1E}" // enregistrement
    static let GS: Character = "\u{1D}" // sous-liste

    @discardableResult
    static func executer(_ script: String) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-"]
        let entree = Pipe(), sortie = Pipe(), erreur = Pipe()
        p.standardInput = entree
        p.standardOutput = sortie
        p.standardError = erreur
        try p.run()
        entree.fileHandleForWriting.write(script.data(using: .utf8)!)
        try? entree.fileHandleForWriting.close()
        let donnees = sortie.fileHandleForReading.readDataToEndOfFile()
        let donneesErreur = erreur.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(data: donneesErreur, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ErreurApplication(msg.isEmpty ? "AppleScript : échec (code \(p.terminationStatus))." : traduireErreur(msg))
        }
        var texte = String(data: donnees, encoding: .utf8) ?? ""
        if texte.hasSuffix("\n") { texte.removeLast() }
        return texte
    }

    /// Chaîne littérale AppleScript (entre guillemets, échappée).
    static func litteral(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Date AppleScript construite sans dépendre des réglages régionaux.
    static func declarationDate(_ nom: String, _ d: Date, finDeJournee: Bool) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return """
        set \(nom) to current date
        set day of \(nom) to 1
        set year of \(nom) to \(c.year!)
        set month of \(nom) to \(c.month!)
        set day of \(nom) to \(c.day!)
        set time of \(nom) to \(finDeJournee ? 86399 : 0)
        """
    }

    private static func traduireErreur(_ msg: String) -> String {
        if msg.contains("-1743") || msg.localizedCaseInsensitiveContains("not authorized") || msg.localizedCaseInsensitiveContains("n'est pas autorisé") {
            return "macOS refuse l'accès à Mail. Autorisez l'application dans Réglages Système > Confidentialité et sécurité > Automatisation."
        }
        if msg.contains("-600") || msg.localizedCaseInsensitiveContains("isn't running") {
            return "Mail n'est pas lancé : ouvrez Mail puis relancez."
        }
        return "AppleScript : " + msg
    }
}
