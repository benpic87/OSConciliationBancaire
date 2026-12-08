import Foundation

final class RegleFournisseur: Codable {
    var nom = ""
    /// Mots recherchés (mots entiers, sans égard à la casse) dans la description du relevé.
    var motifsReleve: [String] = []
    /// Domaines d'expéditeur des courriels de facturation (ex. twilio.com).
    var domainesExpediteur: [String] = []
    /// Devise de facturation : CAD ou USD.
    var devise = "CAD"
    /// Page du portail où télécharger la facture à la main si rien n'est trouvé.
    var portailFacturation: String?
    /// Récupérer les factures par l'API AWS (interface de ligne de commande).
    var utiliserApiAws = false
    /// Ligne sans pièce justificative attendue (ex. paiement de la carte).
    var ignorer = false

    // Mêmes clés que la version Windows : le fichier regles.json est interchangeable.
    enum CodingKeys: String, CodingKey {
        case nom = "Nom"
        case motifsReleve = "MotifsReleve"
        case domainesExpediteur = "DomainesExpediteur"
        case devise = "Devise"
        case portailFacturation = "PortailFacturation"
        case utiliserApiAws = "UtiliserApiAws"
        case ignorer = "Ignorer"
    }

    init(nom: String, motifsReleve: [String] = [], domainesExpediteur: [String] = [], devise: String = "CAD",
         portailFacturation: String? = nil, utiliserApiAws: Bool = false, ignorer: Bool = false) {
        self.nom = nom
        self.motifsReleve = motifsReleve
        self.domainesExpediteur = domainesExpediteur
        self.devise = devise
        self.portailFacturation = portailFacturation
        self.utiliserApiAws = utiliserApiAws
        self.ignorer = ignorer
    }

    required init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nom = try c.decodeIfPresent(String.self, forKey: .nom) ?? ""
        motifsReleve = try c.decodeIfPresent([String].self, forKey: .motifsReleve) ?? []
        domainesExpediteur = try c.decodeIfPresent([String].self, forKey: .domainesExpediteur) ?? []
        devise = try c.decodeIfPresent(String.self, forKey: .devise) ?? "CAD"
        portailFacturation = try c.decodeIfPresent(String.self, forKey: .portailFacturation)
        utiliserApiAws = try c.decodeIfPresent(Bool.self, forKey: .utiliserApiAws) ?? false
        ignorer = try c.decodeIfPresent(Bool.self, forKey: .ignorer) ?? false
    }

    func correspondA(_ description: String) -> Bool {
        motifsReleve.contains { motif in
            let motifEchappe = NSRegularExpression.escapedPattern(for: motif)
            let patron = "(?<![\\p{L}\\d])" + motifEchappe + "(?![\\p{L}\\d])"
            return description.range(of: patron, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    func expediteurCorrespond(_ expediteur: String) -> Bool {
        let e = expediteur.lowercased()
        return domainesExpediteur.contains { d in
            let dom = d.lowercased()
            return e.hasSuffix("@" + dom) || e.hasSuffix("." + dom)
        }
    }
}

final class Configuration: Codable {
    var fournisseurs: [RegleFournisseur] = []

    /// Une facture peut être datée jusqu'à N jours avant la transaction…
    var joursAvant = 7
    /// … ou jusqu'à N jours après (reçu envoyé plus tard).
    var joursApres = 10

    /// Bornes du taux CAD/USD pour reconnaître une facture en dollars américains.
    var tauxChangeMin = Decimal(string: "1.25")!
    var tauxChangeMax = Decimal(string: "1.55")!

    /// Un courriel n'est analysé que s'il contient un de ces mots ou provient d'un fournisseur connu.
    var motsClesFacture: [String] = Configuration.motsClesParDefaut

    /// Boîtes aux lettres de Mail à ne pas parcourir (noms français et anglais).
    var boitesMailExclues: [String] = Configuration.boitesExcluesParDefaut

    /// Accès à AWS : « ClesIam » (clés saisies dans l'application, conservées dans le trousseau)
    /// ou « LigneDeCommande » (profil de l'interface de ligne de commande aws).
    var modeAws = "ClesIam"
    /// Profil de l'interface de ligne de commande AWS (vide = profil par défaut).
    var profilAws = ""

    static let motsClesParDefaut = [
        "facture", "invoice", "reçu", "recu", "receipt", "billing", "facturation",
        "paiement", "payment", "commande", "order", "statement", "relevé", "abonnement", "subscription"
    ]

    static let boitesExcluesParDefaut = [
        "Messages supprimés", "Deleted Messages", "Corbeille", "Trash",
        "Indésirables", "Junk", "Courrier indésirable",
        "Envoyés", "Sent Messages", "Sent", "Éléments envoyés",
        "Brouillons", "Drafts", "Boîte d'envoi", "Outbox",
        "Notes", "Journal"
    ]

    enum CodingKeys: String, CodingKey {
        case fournisseurs = "Fournisseurs"
        case joursAvant = "JoursAvant"
        case joursApres = "JoursApres"
        case tauxChangeMin = "TauxChangeMin"
        case tauxChangeMax = "TauxChangeMax"
        case motsClesFacture = "MotsClesFacture"
        case boitesMailExclues = "BoitesMailExclues"
        case modeAws = "ModeAws"
        case profilAws = "ProfilAws"
    }

    init() {}

    required init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fournisseurs = try c.decodeIfPresent([RegleFournisseur].self, forKey: .fournisseurs) ?? []
        joursAvant = try c.decodeIfPresent(Int.self, forKey: .joursAvant) ?? 7
        joursApres = try c.decodeIfPresent(Int.self, forKey: .joursApres) ?? 10
        tauxChangeMin = try c.decodeIfPresent(Decimal.self, forKey: .tauxChangeMin) ?? Decimal(string: "1.25")!
        tauxChangeMax = try c.decodeIfPresent(Decimal.self, forKey: .tauxChangeMax) ?? Decimal(string: "1.55")!
        motsClesFacture = try c.decodeIfPresent([String].self, forKey: .motsClesFacture) ?? Configuration.motsClesParDefaut
        boitesMailExclues = try c.decodeIfPresent([String].self, forKey: .boitesMailExclues) ?? Configuration.boitesExcluesParDefaut
        modeAws = try c.decodeIfPresent(String.self, forKey: .modeAws) ?? "ClesIam"
        profilAws = try c.decodeIfPresent(String.self, forKey: .profilAws) ?? ""
    }

    func trouverRegle(_ description: String) -> RegleFournisseur? {
        fournisseurs.first { $0.correspondA(description) }
    }

    // MARK: Lecture et écriture

    static func charger(_ chemin: String) throws -> Configuration {
        guard FileManager.default.fileExists(atPath: chemin) else {
            let defaut = parDefaut()
            try defaut.enregistrer(chemin)
            return defaut
        }
        let donnees = try Data(contentsOf: URL(fileURLWithPath: chemin))
        let decodeur = JSONDecoder()
        decodeur.allowsJSON5 = true // commentaires et virgules finales tolérés
        return try decodeur.decode(Configuration.self, from: donnees)
    }

    func enregistrer(_ chemin: String) throws {
        let encodeur = JSONEncoder()
        encodeur.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let donnees = try encodeur.encode(self)
        try donnees.write(to: URL(fileURLWithPath: chemin), options: .atomic)
    }

    static func parDefaut() -> Configuration {
        let cfg = Configuration()
        cfg.fournisseurs = [
            RegleFournisseur(nom: "AWS",
                             motifsReleve: ["AWS", "AMAZON WEB SERVICES", "AMAZON WEB SERV"],
                             domainesExpediteur: ["amazon.com", "amazonaws.com"],
                             devise: "USD",
                             portailFacturation: "https://us-east-1.console.aws.amazon.com/billing/home#/bills",
                             utiliserApiAws: true),
            RegleFournisseur(nom: "Twilio",
                             motifsReleve: ["TWILIO"],
                             domainesExpediteur: ["twilio.com"],
                             devise: "USD",
                             portailFacturation: "https://console.twilio.com/us1/billing/manage-billing/billing-overview"),
            RegleFournisseur(nom: "Frais et intérêts de la carte",
                             motifsReleve: ["FRAIS ANNUELS", "INTERETS", "INTÉRÊTS", "ANNUAL FEE", "INTEREST CHARGES"],
                             ignorer: true)
        ]
        return cfg
    }
}
