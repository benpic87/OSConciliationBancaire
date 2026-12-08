import Foundation

/// Produit le classeur « Rapprochement AAAA-MM.xlsx » sans bibliothèque externe :
/// un fichier .xlsx est une archive ZIP de documents XML (Office Open XML).
enum RapportExcel {
    private static let entetes = ["Date", "Description au relevé", "Montant (CAD)", "Fournisseur", "Statut", "Source", "Pièce", "Détail"]

    // Indices des styles définis dans styles.xml
    private enum Style: Int {
        case normal = 0, entete, date, nombre, trouvee, probable, manquante, ignoree, gras, lien
    }

    static func produire(_ transactions: [Transaction], dossier: String, nomPeriode: String) throws -> String {
        let chemin = Outils.cheminUnique(dossier, Outils.nomFichierSur("Rapprochement \(nomPeriode)"), ".xlsx")
        let temp = (NSTemporaryDirectory() as NSString).appendingPathComponent("ComptaFactures_xlsx_" + UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(atPath: (temp as NSString).appendingPathComponent("_rels"), withIntermediateDirectories: true)
        try fm.createDirectory(atPath: (temp as NSString).appendingPathComponent("xl/_rels"), withIntermediateDirectories: true)
        try fm.createDirectory(atPath: (temp as NSString).appendingPathComponent("xl/worksheets"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: temp) }

        func ecrire(_ relatif: String, _ contenu: String) throws {
            try contenu.write(toFile: (temp as NSString).appendingPathComponent(relatif), atomically: true, encoding: .utf8)
        }
        try ecrire("[Content_Types].xml", contentTypes)
        try ecrire("_rels/.rels", rels)
        try ecrire("xl/workbook.xml", workbook)
        try ecrire("xl/_rels/workbook.xml.rels", workbookRels)
        try ecrire("xl/styles.xml", styles)
        try ecrire("xl/worksheets/sheet1.xml", feuille(transactions))

        // Compression avec l'outil zip de macOS (présent sur tous les Mac).
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = URL(fileURLWithPath: temp)
        p.arguments = ["-r", "-X", "-q", chemin, "[Content_Types].xml", "_rels", "xl"]
        p.standardOutput = FileHandle.nullDevice
        let err = Pipe()
        p.standardError = err
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw ErreurApplication("Création du classeur impossible : \(msg.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return chemin
    }

    // MARK: Feuille

    private static func feuille(_ transactions: [Transaction]) -> String {
        var lignes = ""
        var r = 1

        func cellule(_ col: Int, _ ligne: Int, texte: String, style: Style) -> String {
            "<c r=\"\(colonne(col))\(ligne)\" s=\"\(style.rawValue)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(xml(texte))</t></is></c>"
        }
        func celluleNombre(_ col: Int, _ ligne: Int, valeur: String, style: Style) -> String {
            "<c r=\"\(colonne(col))\(ligne)\" s=\"\(style.rawValue)\"><v>\(valeur)</v></c>"
        }

        lignes += "<row r=\"1\">"
        for (i, e) in entetes.enumerated() { lignes += cellule(i + 1, 1, texte: e, style: .entete) }
        lignes += "</row>"

        for t in transactions {
            r += 1
            let styleStatut: Style
            switch t.statut {
            case .trouvee: styleStatut = .trouvee
            case .probable: styleStatut = .probable
            case .manquante: styleStatut = .manquante
            case .ignoree: styleStatut = .ignoree
            }
            lignes += "<row r=\"\(r)\">"
            lignes += celluleNombre(1, r, valeur: serieExcel(t.date), style: .date)
            lignes += cellule(2, r, texte: t.description, style: .normal)
            lignes += celluleNombre(3, r, valeur: Outils.deuxDecimales(t.montant), style: .nombre)
            lignes += cellule(4, r, texte: t.fournisseur, style: .normal)
            lignes += cellule(5, r, texte: t.statut.libelle, style: styleStatut)
            lignes += cellule(6, r, texte: t.source, style: .normal)
            if let piece = t.cheminPiece, FileManager.default.fileExists(atPath: piece) {
                let nom = (piece as NSString).lastPathComponent.replacingOccurrences(of: "\"", with: "")
                // Lien relatif : le classeur et les pièces restent ensemble dans le même dossier.
                let formule = "HYPERLINK(\"\(nom)\",\"\(nom)\")"
                lignes += "<c r=\"\(colonne(7))\(r)\" s=\"\(Style.lien.rawValue)\" t=\"str\"><f>\(xml(formule))</f><v>\(xml(nom))</v></c>"
            }
            lignes += cellule(8, r, texte: t.detail, style: .normal)
            lignes += "</row>"
        }
        let derniereLigneDonnees = r

        // Totaux par statut
        r += 1
        let groupes = Dictionary(grouping: transactions, by: { $0.statut }).sorted { $0.key < $1.key }
        for (statut, liste) in groupes {
            r += 1
            let total = liste.reduce(Decimal(0)) { $0 + $1.montant }
            lignes += "<row r=\"\(r)\">"
            lignes += cellule(2, r, texte: "\(statut.libelle) : \(liste.count) ligne(s)", style: .gras)
            lignes += celluleNombre(3, r, valeur: Outils.deuxDecimales(total), style: .nombre)
            lignes += "</row>"
        }

        let largeurDescription = min(45, max(12, transactions.map { $0.description.count }.max() ?? 12))
        let largeurFournisseur = min(30, max(12, transactions.map { $0.fournisseur.count }.max() ?? 12))
        let largeurSource = min(40, max(10, transactions.map { $0.source.count }.max() ?? 10))
        let largeurPiece = min(50, max(10, transactions.compactMap { $0.cheminPiece.map { ($0 as NSString).lastPathComponent.count } }.max() ?? 10))

        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        <sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
        <cols>
        <col min="1" max="1" width="12" customWidth="1"/>
        <col min="2" max="2" width="\(largeurDescription + 2)" customWidth="1"/>
        <col min="3" max="3" width="14" customWidth="1"/>
        <col min="4" max="4" width="\(largeurFournisseur + 2)" customWidth="1"/>
        <col min="5" max="5" width="12" customWidth="1"/>
        <col min="6" max="6" width="\(largeurSource + 2)" customWidth="1"/>
        <col min="7" max="7" width="\(largeurPiece + 2)" customWidth="1"/>
        <col min="8" max="8" width="70" customWidth="1"/>
        </cols>
        <sheetData>\(lignes)</sheetData>
        <autoFilter ref="A1:H\(derniereLigneDonnees)"/>
        </worksheet>
        """
    }

    private static func colonne(_ n: Int) -> String {
        var n = n, s = ""
        while n > 0 {
            let r = (n - 1) % 26
            s = String(UnicodeScalar(UInt8(65 + r))) + s
            n = (n - 1) / 26
        }
        return s
    }

    /// Numéro de série Excel (jours depuis le 30 décembre 1899).
    private static func serieExcel(_ d: Date) -> String {
        var c = DateComponents()
        c.year = 1899; c.month = 12; c.day = 30
        let origine = Calendar.current.date(from: c)!
        return String(Outils.joursEntre(origine, d))
    }

    private static func xml(_ s: String) -> String {
        var r = ""
        for u in s.unicodeScalars {
            switch u {
            case "&": r += "&amp;"
            case "<": r += "&lt;"
            case ">": r += "&gt;"
            case "\"": r += "&quot;"
            case "\n", "\t": r.unicodeScalars.append(u)
            default:
                // Les caractères de contrôle sont interdits en XML 1.0.
                if u.value < 0x20 || u.value == 0xFFFE || u.value == 0xFFFF { continue }
                r.unicodeScalars.append(u)
            }
        }
        return r
    }

    // MARK: Documents fixes

    private static let contentTypes = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
    <Default Extension="xml" ContentType="application/xml"/>
    <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
    <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
    <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
    </Types>
    """

    private static let rels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
    </Relationships>
    """

    private static let workbook = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
    <sheets><sheet name="Rapprochement" sheetId="1" r:id="rId1"/></sheets>
    </workbook>
    """

    private static let workbookRels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
    <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
    </Relationships>
    """

    private static let styles = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
    <numFmts count="2">
    <numFmt numFmtId="164" formatCode="yyyy\\-mm\\-dd"/>
    <numFmt numFmtId="165" formatCode="#,##0.00"/>
    </numFmts>
    <fonts count="3">
    <font><sz val="11"/><name val="Calibri"/></font>
    <font><b/><sz val="11"/><name val="Calibri"/></font>
    <font><u/><sz val="11"/><color rgb="FF0563C1"/><name val="Calibri"/></font>
    </fonts>
    <fills count="7">
    <fill><patternFill patternType="none"/></fill>
    <fill><patternFill patternType="gray125"/></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFDDE4EE"/><bgColor indexed="64"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFC6EFCE"/><bgColor indexed="64"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFFFEB9C"/><bgColor indexed="64"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFFFC7CE"/><bgColor indexed="64"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFEDEDED"/><bgColor indexed="64"/></patternFill></fill>
    </fills>
    <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
    <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
    <cellXfs count="10">
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
    <xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/>
    <xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
    <xf numFmtId="165" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
    <xf numFmtId="0" fontId="0" fillId="3" borderId="0" xfId="0" applyFill="1"/>
    <xf numFmtId="0" fontId="0" fillId="4" borderId="0" xfId="0" applyFill="1"/>
    <xf numFmtId="0" fontId="0" fillId="5" borderId="0" xfId="0" applyFill="1"/>
    <xf numFmtId="0" fontId="0" fillId="6" borderId="0" xfId="0" applyFill="1"/>
    <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>
    <xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1"/>
    </cellXfs>
    <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
    </styleSheet>
    """
}
