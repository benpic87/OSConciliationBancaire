import Foundation

/// Récupère les factures AWS par l'API Invoicing : ListInvoiceSummaries puis GetInvoicePDF.
/// Autorisations IAM requises : invoicing:ListInvoiceSummaries et invoicing:GetInvoicePDF
/// (sts:GetCallerIdentity ne demande aucune autorisation particulière).
final class SourceAws {
    private let client: ClientAws
    private let journal: (String) -> Void

    init(client: ClientAws, journal: @escaping (String) -> Void) {
        self.client = client
        self.journal = journal
    }

    func collecter(periodes: [(annee: Int, mois: Int)]) throws -> [Candidat] {
        var res: [Candidat] = []
        let compte = try client.compte()
        journal("AWS : compte \(compte), \(client.description).")

        let selecteur: [String: Any] = ["ResourceType": "ACCOUNT_ID", "Value": compte]
        var vues = Set<String>()
        for p in periodes where vues.insert("\(p.annee)-\(p.mois)").inserted {
            let filtre: [String: Any] = ["BillingPeriod": ["Month": p.mois, "Year": p.annee]]
            let doc = try client.invoicing("ListInvoiceSummaries", ["Selector": selecteur, "Filter": filtre])
            guard let factures = doc["InvoiceSummaries"] as? [[String: Any]] else { continue }

            for f in factures {
                guard let idFacture = f["InvoiceId"] as? String else { continue }
                let emise = SourceAws.lireDate(f["IssuedDate"]) ?? SourceAws.premierJourDuMoisSuivant(p.annee, p.mois)
                var montants: [MontantDevise] = []
                SourceAws.ajouterMontant(f, "PaymentCurrencyAmount", &montants)
                SourceAws.ajouterMontant(f, "BaseCurrencyAmount", &montants)
                SourceAws.ajouterMontant(f, "TaxCurrencyAmount", &montants)

                journal("AWS : facture \(idFacture) du \(Outils.jour(emise)) — "
                        + montants.map { "\(Outils.deuxDecimales($0.valeur)) \($0.devise ?? "")" }.joined(separator: " / "))

                res.append(Candidat(
                    reference: "aws:" + idFacture, source: "AWS", date: emise, expediteur: "aws.amazon.com",
                    objet: "Facture AWS \(idFacture) (\(p.annee)-\(String(format: "%02d", p.mois)))",
                    montants: montants,
                    enregistrer: { [self] dossier, nomBase in try telechargerPdf(idFacture, dossier: dossier, nomBase: nomBase) }))
            }
        }
        if res.isEmpty { journal("AWS : aucune facture pour les périodes demandées (les factures sont celles du compte payeur).") }
        return res
    }

    private func telechargerPdf(_ idFacture: String, dossier: String, nomBase: String) throws -> String? {
        let doc = try client.invoicing("GetInvoicePDF", ["InvoiceId": idFacture])
        guard let pdf = doc["InvoicePDF"] as? [String: Any], let url = pdf["DocumentUrl"] as? String else {
            throw ErreurApplication("AWS : PDF introuvable pour la facture \(idFacture).")
        }
        let chemin = Outils.cheminUnique(dossier, nomBase, ".pdf")
        try SourceAws.telecharger(url, vers: chemin)

        if let supps = pdf["SupplementalDocuments"] as? [[String: Any]] {
            var n = 1
            for s in supps {
                guard let u = s["DocumentUrl"] as? String else { continue }
                try SourceAws.telecharger(u, vers: Outils.cheminUnique(dossier, "\(nomBase)_annexe\(n)", ".pdf"))
                n += 1
            }
        }
        return chemin
    }

    /// Les adresses retournées sont présignées : aucune authentification supplémentaire.
    private static func telecharger(_ url: String, vers chemin: String) throws {
        guard let u = URL(string: url) else { throw ErreurApplication("AWS : adresse de téléchargement invalide.") }
        let (donnees, reponse) = try ClientAwsSigV4.executer(URLRequest(url: u))
        guard (200..<300).contains(reponse.statusCode) else { throw ErreurApplication("AWS : téléchargement du PDF refusé (\(reponse.statusCode)).") }
        try donnees.write(to: URL(fileURLWithPath: chemin))
    }

    private static func ajouterMontant(_ f: [String: Any], _ propriete: String, _ montants: inout [MontantDevise]) {
        guard let m = f[propriete] as? [String: Any] else { return }
        let devise = m["CurrencyCode"] as? String
        var valeur: Decimal?
        if let s = m["TotalAmount"] as? String { valeur = Decimal(string: s, locale: nil) }
        else if let n = m["TotalAmount"] as? NSNumber { valeur = n.decimalValue }
        guard let v = valeur, v > 0 else { return }
        let arrondi = Outils.arrondi2(v)
        if !montants.contains(where: { $0.valeur == arrondi && $0.devise == devise }) {
            montants.append(MontantDevise(valeur: arrondi, devise: devise))
        }
    }

    private static func lireDate(_ valeur: Any?) -> Date? {
        if let n = valeur as? NSNumber { return Date(timeIntervalSince1970: n.doubleValue) } // secondes depuis 1970
        if let s = valeur as? String {
            let iso = ISO8601DateFormatter()
            if let d = iso.date(from: s) { return d }
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return iso.date(from: s)
        }
        return nil
    }

    private static func premierJourDuMoisSuivant(_ annee: Int, _ mois: Int) -> Date {
        var c = DateComponents()
        c.year = annee; c.month = mois; c.day = 1
        return Outils.ajouterMois(Calendar.current.date(from: c)!, 1)
    }
}
