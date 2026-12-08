import CryptoKit
import Foundation

/// Accès à AWS : soit par des clés IAM saisies dans l'application (appels HTTPS signés Signature V4,
/// sans rien installer), soit par l'interface de ligne de commande `aws` et un profil déjà configuré.
protocol ClientAws {
    /// Identifiant du compte (sts:GetCallerIdentity).
    func compte() throws -> String
    /// Appelle une opération de l'API Invoicing (ex. « ListInvoiceSummaries ») avec un corps JSON; retourne le JSON de réponse.
    func invoicing(_ operation: String, _ corps: [String: Any]) throws -> [String: Any]
    var description: String { get }
}

// MARK: - Clés IAM (Signature V4)

struct ClesIam {
    var idCle: String
    var cleSecrete: String
    var jetonSession: String?

    var valides: Bool { !idCle.isEmpty && !cleSecrete.isEmpty }
}

final class ClientAwsSigV4: ClientAws {
    private let cles: ClesIam
    private let region = "us-east-1" // seul point de terminaison de l'API Invoicing

    init(cles: ClesIam) { self.cles = cles }

    var description: String { "clés IAM (\(cles.idCle.prefix(4))…\(cles.idCle.suffix(4)))" }

    func compte() throws -> String {
        var req = URLRequest(url: URL(string: "https://sts.\(region).amazonaws.com/")!)
        req.httpMethod = "POST"
        req.httpBody = "Action=GetCallerIdentity&Version=2011-06-15".data(using: .utf8)
        req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let json = try envoyer(req, service: "sts")
        guard let reponse = json["GetCallerIdentityResponse"] as? [String: Any],
              let resultat = reponse["GetCallerIdentityResult"] as? [String: Any],
              let compte = resultat["Account"] as? String else {
            throw ErreurApplication("AWS : réponse de STS illisible.")
        }
        return compte
    }

    func invoicing(_ operation: String, _ corps: [String: Any]) throws -> [String: Any] {
        var req = URLRequest(url: URL(string: "https://invoicing.\(region).api.aws/")!)
        req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: corps)
        req.setValue("application/x-amz-json-1.0", forHTTPHeaderField: "Content-Type")
        req.setValue("Invoicing.\(operation)", forHTTPHeaderField: "X-Amz-Target")
        return try envoyer(req, service: "invoicing")
    }

    // MARK: Signature V4

    private func envoyer(_ requete: URLRequest, service: String) throws -> [String: Any] {
        var req = requete
        signer(&req, service: service)
        let (donnees, reponse) = try ClientAwsSigV4.executer(req)
        let texte = String(data: donnees, encoding: .utf8) ?? ""
        let json = (try? JSONSerialization.jsonObject(with: donnees)) as? [String: Any]
        if !(200..<300).contains(reponse.statusCode) {
            let type = (json?["__type"] as? String ?? json?["code"] as? String ?? "")
                .components(separatedBy: "#").last ?? ""
            let message = json?["message"] as? String ?? json?["Message"] as? String ?? texte.prefix(300).description
            if type.contains("AccessDenied") || reponse.statusCode == 403 {
                throw ErreurApplication("AWS : accès refusé (\(service) \(req.value(forHTTPHeaderField: "X-Amz-Target") ?? "")). Vérifiez la politique IAM de l'utilisateur : invoicing:ListInvoiceSummaries et invoicing:GetInvoicePDF. \(message)")
            }
            throw ErreurApplication("AWS (\(reponse.statusCode)) \(type) : \(message)")
        }
        guard let json else { throw ErreurApplication("AWS : réponse JSON illisible.") }
        return json
    }

    private func signer(_ req: inout URLRequest, service: String) {
        let maintenant = Date()
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "UTC")
        df.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let amzDate = df.string(from: maintenant)
        let jour = String(amzDate.prefix(8))

        let url = req.url!
        let hote = url.host!
        let corps = req.httpBody ?? Data()
        let hachageCorps = ClientAwsSigV4.hex(SHA256.hash(data: corps))

        req.setValue(hote, forHTTPHeaderField: "Host")
        req.setValue(amzDate, forHTTPHeaderField: "X-Amz-Date")
        req.setValue(hachageCorps, forHTTPHeaderField: "X-Amz-Content-Sha256")
        if let jeton = cles.jetonSession, !jeton.isEmpty { req.setValue(jeton, forHTTPHeaderField: "X-Amz-Security-Token") }

        // En-têtes signés : tous ceux que nous avons posés, en minuscules et triés.
        let entetes = (req.allHTTPHeaderFields ?? [:])
            .map { (cle: $0.key.lowercased(), valeur: $0.value.trimmingCharacters(in: .whitespaces)) }
            .filter { $0.cle != "accept" }
            .sorted { $0.cle < $1.cle }
        let entetesCanoniques = entetes.map { "\($0.cle):\($0.valeur)\n" }.joined()
        let entetesSignes = entetes.map(\.cle).joined(separator: ";")

        let chemin = url.path.isEmpty ? "/" : url.path
        let requeteCanonique = [
            req.httpMethod ?? "POST", chemin, url.query ?? "", entetesCanoniques, entetesSignes, hachageCorps
        ].joined(separator: "\n")

        let portee = "\(jour)/\(region)/\(service)/aws4_request"
        let aSigner = [
            "AWS4-HMAC-SHA256", amzDate, portee, ClientAwsSigV4.hex(SHA256.hash(data: Data(requeteCanonique.utf8)))
        ].joined(separator: "\n")

        let kDate = ClientAwsSigV4.hmac(Data("AWS4\(cles.cleSecrete)".utf8), jour)
        let kRegion = ClientAwsSigV4.hmac(kDate, region)
        let kService = ClientAwsSigV4.hmac(kRegion, service)
        let kSignature = ClientAwsSigV4.hmac(kService, "aws4_request")
        let signature = ClientAwsSigV4.hex(HMAC<SHA256>.authenticationCode(for: Data(aSigner.utf8), using: SymmetricKey(data: kSignature)))

        req.setValue("AWS4-HMAC-SHA256 Credential=\(cles.idCle)/\(portee), SignedHeaders=\(entetesSignes), Signature=\(signature)",
                     forHTTPHeaderField: "Authorization")
    }

    private static func hmac(_ cle: Data, _ message: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: cle)))
    }

    private static func hex<D: Sequence>(_ octets: D) -> String where D.Element == UInt8 {
        octets.map { String(format: "%02x", $0) }.joined()
    }

    /// Requête HTTP synchrone (nous sommes déjà sur un fil de travail).
    static func executer(_ req: URLRequest) throws -> (Data, HTTPURLResponse) {
        let semaphore = DispatchSemaphore(value: 0)
        var resultat: Result<(Data, HTTPURLResponse), Error> = .failure(ErreurApplication("AWS : aucune réponse."))
        URLSession.shared.dataTask(with: req) { data, reponse, erreur in
            if let erreur { resultat = .failure(erreur) }
            else if let data, let http = reponse as? HTTPURLResponse { resultat = .success((data, http)) }
            semaphore.signal()
        }.resume()
        semaphore.wait()
        return try resultat.get()
    }
}

// MARK: - Interface de ligne de commande `aws`

final class ClientAwsCli: ClientAws {
    private let profil: String

    init(profil: String) { self.profil = profil.trimmingCharacters(in: .whitespaces) }

    var description: String { profil.isEmpty ? "ligne de commande aws (profil par défaut)" : "ligne de commande aws (profil \(profil))" }

    func compte() throws -> String {
        let doc = try json(executer("sts", "get-caller-identity"))
        guard let compte = doc["Account"] as? String else { throw ErreurApplication("AWS : identifiant de compte introuvable.") }
        return compte
    }

    func invoicing(_ operation: String, _ corps: [String: Any]) throws -> [String: Any] {
        // ListInvoiceSummaries → list-invoice-summaries ; les champs du corps deviennent des options --nom-en-kebab.
        var args = ["invoicing", ClientAwsCli.kebab(operation)]
        for (cle, valeur) in corps {
            args.append("--" + ClientAwsCli.kebab(cle))
            if let s = valeur as? String { args.append(s) }
            else { args.append(String(data: try JSONSerialization.data(withJSONObject: valeur), encoding: .utf8) ?? "{}") }
        }
        return try json(executer(args))
    }

    private static func kebab(_ s: String) -> String {
        var r = ""
        for (i, c) in s.enumerated() {
            if c.isUppercase {
                if i > 0 { r.append("-") }
                r.append(c.lowercased())
            } else { r.append(c) }
        }
        return r.replacingOccurrences(of: "p-d-f", with: "pdf")
    }

    private func json(_ texte: String) throws -> [String: Any] {
        guard let data = texte.data(using: .utf8),
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ErreurApplication("AWS : réponse JSON illisible.")
        }
        return obj
    }

    private func executer(_ arguments: String...) throws -> String { try executer(arguments) }

    private func executer(_ arguments: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        var args = ["aws"] + arguments
        args += ["--region", "us-east-1", "--output", "json"] // point de terminaison de l'API Invoicing
        if !profil.isEmpty { args += ["--profile", profil] }
        p.arguments = args
        // Les applications lancées depuis le Finder n'héritent pas du PATH du terminal : on ajoute les emplacements usuels.
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", env["PATH"] ?? ""].joined(separator: ":")
        p.environment = env

        let sortie = Pipe(), erreur = Pipe()
        p.standardOutput = sortie
        p.standardError = erreur
        do { try p.run() } catch { throw ErreurApplication("Impossible de lancer « aws » : \(error.localizedDescription)") }
        let donnees = sortie.fileHandleForReading.readDataToEndOfFile()
        let donneesErreur = erreur.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(data: donneesErreur, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ErreurApplication("aws \(arguments.prefix(2).joined(separator: " ")) : \(msg)")
        }
        return String(data: donnees, encoding: .utf8) ?? ""
    }
}

// MARK: - Trousseau

/// Conservation des clés IAM dans le trousseau macOS (jamais dans regles.json).
enum Trousseau {
    private static let service = "ComptaFactures — clés IAM AWS"

    static func lire() -> ClesIam? {
        guard let idCle = lire(compte: "idCle"), let secret = lire(compte: "cleSecrete") else { return nil }
        return ClesIam(idCle: idCle, cleSecrete: secret, jetonSession: lire(compte: "jetonSession"))
    }

    static func enregistrer(_ cles: ClesIam) throws {
        try ecrire(compte: "idCle", cles.idCle)
        try ecrire(compte: "cleSecrete", cles.cleSecrete)
        try ecrire(compte: "jetonSession", cles.jetonSession ?? "")
    }

    static func effacer() {
        for c in ["idCle", "cleSecrete", "jetonSession"] {
            SecItemDelete(requete(c) as CFDictionary)
        }
    }

    private static func requete(_ compte: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: compte]
    }

    private static func lire(compte: String) -> String? {
        var q = requete(compte)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        let s = String(data: data, encoding: .utf8) ?? ""
        return s.isEmpty ? nil : s
    }

    private static func ecrire(compte: String, _ valeur: String) throws {
        let data = Data(valeur.utf8)
        let q = requete(compte)
        let statut = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if statut == errSecItemNotFound {
            var ajout = q
            ajout[kSecValueData as String] = data
            let s = SecItemAdd(ajout as CFDictionary, nil)
            if s != errSecSuccess { throw ErreurApplication("Trousseau : enregistrement impossible (code \(s)).") }
        } else if statut != errSecSuccess {
            throw ErreurApplication("Trousseau : mise à jour impossible (code \(statut)).")
        }
    }
}
