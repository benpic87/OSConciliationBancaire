import AppKit
import SwiftUI

/// Copie modifiable d'une règle de fournisseur (les listes sont saisies séparées par des virgules).
struct RegleEdition: Identifiable, Equatable {
    let id = UUID()
    var nom = "Nouveau fournisseur"
    var motifs = ""
    var domaines = ""
    var devise = "CAD"
    var portail = ""
    var ignorer = false

    init() {}

    init(_ r: RegleFournisseur) {
        nom = r.nom
        motifs = r.motifsReleve.joined(separator: ", ")
        domaines = r.domainesExpediteur.joined(separator: ", ")
        devise = r.devise.uppercased() == "USD" ? "USD" : "CAD"
        portail = r.portailFacturation ?? ""
        ignorer = r.ignorer
    }

    var regle: RegleFournisseur {
        RegleFournisseur(nom: nom.trimmingCharacters(in: .whitespaces),
                         motifsReleve: EditeurRegles.liste(motifs),
                         domainesExpediteur: EditeurRegles.liste(domaines).map { $0.lowercased() },
                         devise: devise,
                         portailFacturation: portail.trimmingCharacters(in: .whitespaces).isEmpty ? nil : portail.trimmingCharacters(in: .whitespaces),
                         ignorer: ignorer)
    }
}

/// Fenêtre « Règles » : fournisseurs et réglages généraux, sans toucher au fichier JSON.
struct EditeurRegles: View {
    let cheminConfig: String
    let fermer: () -> Void
    let ouvrirFichier: () -> Void

    @State private var regles: [RegleEdition] = []
    @State private var selection: RegleEdition.ID?
    @State private var joursAvant = 7
    @State private var joursApres = 10
    @State private var tauxMin = "1.25"
    @State private var tauxMax = "1.55"
    @State private var motsCles = ""
    @State private var boitesExclues = ""
    @State private var essai = ""
    @State private var erreur: String?
    @State private var original: Configuration?

    static func liste(_ texte: String) -> [String] {
        texte.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                fournisseurs.tabItem { Text("Fournisseurs") }
                generaux.tabItem { Text("Réglages généraux") }
            }
            .padding([.horizontal, .top], 12)

            Divider().padding(.top, 8)
            HStack {
                Button("Ouvrir le fichier JSON…") { ouvrirFichier() }
                    .buttonStyle(.link)
                    .help("Pour les utilisateurs avancés : le même réglage, en texte.")
                Spacer()
                if let erreur { Text(erreur).foregroundStyle(.red).font(.callout) }
                Button("Annuler", role: .cancel) { fermer() }
                    .keyboardShortcut(.cancelAction)
                Button("Enregistrer") { enregistrer() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 820, height: 560)
        .onAppear(perform: charger)
        .onChange(of: regles) { _ in erreur = nil }
        .onChange(of: tauxMin) { _ in erreur = nil }
        .onChange(of: tauxMax) { _ in erreur = nil }
    }

    // MARK: Onglet Fournisseurs

    private var fournisseurs: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(regles) { r in
                        HStack {
                            Text(r.nom.isEmpty ? "(sans nom)" : r.nom)
                            Spacer()
                            if r.ignorer { Text("ignoré").font(.caption).foregroundStyle(.secondary) }
                            else if r.devise == "USD" { Text("USD").font(.caption).foregroundStyle(.secondary) }
                        }
                        .tag(r.id)
                    }
                    .onMove { regles.move(fromOffsets: $0, toOffset: $1) }
                }
                HStack(spacing: 0) {
                    Button { ajouter() } label: { Image(systemName: "plus").frame(width: 24, height: 20) }
                        .help("Ajouter un fournisseur")
                    Button { supprimer() } label: { Image(systemName: "minus").frame(width: 24, height: 20) }
                        .disabled(selection == nil)
                        .help("Supprimer le fournisseur choisi")
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(4)
            }
            .frame(minWidth: 200, idealWidth: 220, maxWidth: 280)

            VStack(alignment: .leading, spacing: 0) {
                if let i = regles.firstIndex(where: { $0.id == selection }) {
                    formulaire($regles[i])
                } else {
                    Text("Choisis un fournisseur à gauche, ou ajoute-en un avec +.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                essaiRelevé.padding(10)
            }
            .frame(minWidth: 480)
        }
    }

    private func formulaire(_ r: Binding<RegleEdition>) -> some View {
        Form {
            TextField("Nom", text: r.nom)
            Toggle("Aucune pièce attendue (frais, intérêts, paiements…)", isOn: r.ignorer)

            Section {
                TextField("Mots dans le relevé", text: r.motifs, prompt: Text("ex. TWILIO, SENDGRID"))
                aide("Une dépense appartient à ce fournisseur si sa description contient un de ces mots (mot entier, majuscules ou minuscules). Sépare-les par des virgules.")
            }

            if !r.wrappedValue.ignorer {
                Section {
                    TextField("Domaines des courriels", text: r.domaines, prompt: Text("ex. twilio.com"))
                    aide("Adresse d'envoi des factures : « twilio.com » reconnaît invoices@twilio.com.")
                    Picker("Devise de la facture", selection: r.devise) {
                        Text("Dollars canadiens").tag("CAD")
                        Text("Dollars américains").tag("USD")
                    }
                    .pickerStyle(.radioGroup)
                    .horizontalRadioGroupLayout()
                    if r.wrappedValue.devise == "USD" {
                        aide("La facture en USD est acceptée si le montant du relevé correspond à un taux de change entre \(tauxMin) et \(tauxMax).")
                    }
                }
                Section {
                    HStack {
                        TextField("Portail de facturation", text: r.portail, prompt: Text("https://…"))
                        Button("Ouvrir") {
                            if let url = URL(string: r.wrappedValue.portail) { NSWorkspace.shared.open(url) }
                        }
                        .disabled(URL(string: r.wrappedValue.portail)?.scheme == nil)
                    }
                    aide("Ouvert par un double-clic sur la ligne quand la facture est introuvable.")
                }
            }
        }
        .formStyle(.grouped)
    }

    private var essaiRelevé: some View {
        let cfg = configuration()
        let texte = essai.trimmingCharacters(in: .whitespaces)
        let regle = texte.isEmpty ? nil : cfg.trouverRegle(texte)
        return HStack {
            Text("Essayer :").foregroundStyle(.secondary)
            TextField("", text: $essai, prompt: Text("colle une ligne du relevé, ex. TWILIO SENDGRID"))
                .textFieldStyle(.roundedBorder)
            Group {
                if texte.isEmpty { Text(" ") }
                else if let regle { Text("→ \(regle.nom)").foregroundStyle(.green) }
                else { Text("→ aucun fournisseur (recherche générale)").foregroundStyle(.orange) }
            }
            .frame(minWidth: 120, alignment: .leading)
            .fixedSize()
        }
        .font(.callout)
    }

    // MARK: Onglet Réglages généraux

    private var generaux: some View {
        Form {
            Section("Fenêtre de dates") {
                Stepper("Facture datée jusqu'à \(joursAvant) jour(s) avant la dépense", value: $joursAvant, in: 0...60)
                Stepper("… ou jusqu'à \(joursApres) jour(s) après", value: $joursApres, in: 0...60)
            }
            Section("Taux de change USD → CAD accepté") {
                HStack {
                    TextField("Minimum", text: $tauxMin).frame(width: 160)
                    TextField("Maximum", text: $tauxMax).frame(width: 160)
                }
            }
            Section("Courriels") {
                TextField("Mots-clés de facture", text: $motsCles, axis: .vertical).lineLimit(2...4)
                aide("Un courriel n'est lu que s'il contient un de ces mots ou vient d'un fournisseur connu.")
                TextField("Boîtes de Mail à ignorer", text: $boitesExclues, axis: .vertical).lineLimit(2...4)
            }
        }
        .formStyle(.grouped)
    }

    private func aide(_ texte: String) -> some View {
        Text(texte).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Actions

    private func charger() {
        let cfg = (try? Configuration.charger(cheminConfig)) ?? Configuration.parDefaut()
        original = cfg
        regles = cfg.fournisseurs.map(RegleEdition.init)
        selection = regles.first?.id
        joursAvant = cfg.joursAvant
        joursApres = cfg.joursApres
        tauxMin = Outils.deuxDecimales(cfg.tauxChangeMin)
        tauxMax = Outils.deuxDecimales(cfg.tauxChangeMax)
        motsCles = cfg.motsClesFacture.joined(separator: ", ")
        boitesExclues = cfg.boitesMailExclues.joined(separator: ", ")
    }

    private func ajouter() {
        let r = RegleEdition()
        regles.append(r)
        selection = r.id
    }

    private func supprimer() {
        guard let i = regles.firstIndex(where: { $0.id == selection }) else { return }
        regles.remove(at: i)
        selection = regles.isEmpty ? nil : regles[min(i, regles.count - 1)].id
    }

    private func configuration() -> Configuration {
        let cfg = Configuration()
        cfg.fournisseurs = regles.map(\.regle)
        cfg.joursAvant = joursAvant
        cfg.joursApres = joursApres
        cfg.tauxChangeMin = Outils.lireMontant(tauxMin) ?? original?.tauxChangeMin ?? cfg.tauxChangeMin
        cfg.tauxChangeMax = Outils.lireMontant(tauxMax) ?? original?.tauxChangeMax ?? cfg.tauxChangeMax
        cfg.motsClesFacture = Self.liste(motsCles)
        cfg.boitesMailExclues = Self.liste(boitesExclues)
        return cfg
    }

    private func enregistrer() {
        if let vide = regles.first(where: { $0.nom.trimmingCharacters(in: .whitespaces).isEmpty }) {
            selection = vide.id; erreur = "Chaque fournisseur doit avoir un nom."; return
        }
        if let sansMot = regles.first(where: { Self.liste($0.motifs).isEmpty }) {
            selection = sansMot.id; erreur = "« \(sansMot.nom) » : indique au moins un mot du relevé."; return
        }
        guard let min = Outils.lireMontant(tauxMin), let max = Outils.lireMontant(tauxMax), min > 0, min <= max else {
            erreur = "Taux de change : minimum et maximum invalides."; return
        }
        do {
            try configuration().enregistrer(cheminConfig)
            fermer()
        } catch {
            erreur = "Enregistrement impossible : \(error.localizedDescription)"
        }
    }
}
