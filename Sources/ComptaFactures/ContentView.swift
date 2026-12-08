import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var modele = Modele()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            entete
            Divider()
            VSplitView {
                grille.frame(minHeight: 200)
                journal.frame(minHeight: 100)
            }
        }
        .padding(10)
        .frame(minWidth: 1100, minHeight: 700)
        .alert("Erreur", isPresented: Binding(get: { modele.erreur != nil }, set: { if !$0 { modele.erreur = nil } })) {
            Button("OK") { modele.erreur = nil }
        } message: {
            Text(modele.erreur ?? "")
        }
    }

    // MARK: En-tête (paramètres)

    private var entete: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
            GridRow {
                Text("Relevé (OFX ou CSV) :")
                TextField("", text: $modele.cheminReleve).textFieldStyle(.roundedBorder)
                Button("Parcourir…") { choisirReleve() }
            }
            GridRow {
                Text("Dossier des pièces :")
                TextField("", text: $modele.dossierSortie).textFieldStyle(.roundedBorder)
                Button("Parcourir…") { choisirSortie() }
            }
            GridRow {
                Color.clear.frame(width: 0, height: 0)
                HStack(spacing: 14) {
                    Toggle("Chercher dans Mail", isOn: $modele.chercherMail)
                    Toggle("Factures AWS par API :", isOn: $modele.chercherAws)
                    Picker("", selection: $modele.modeAws) {
                        Text("Clés IAM").tag("ClesIam")
                        Text("Ligne de commande aws").tag("LigneDeCommande")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                    .disabled(!modele.chercherAws)
                    Button("Modifier les règles…") { modele.ouvrirRegles() }
                }
                .gridCellColumns(2)
            }
            if modele.chercherAws {
                GridRow {
                    Color.clear.frame(width: 0, height: 0)
                    HStack(spacing: 8) {
                        if modele.modeAws == "ClesIam" {
                            Text("Identifiant :")
                            TextField("AKIA…", text: $modele.idCleAws).textFieldStyle(.roundedBorder).frame(width: 190)
                            Text("Clé secrète :")
                            SecureField("", text: $modele.cleSecreteAws).textFieldStyle(.roundedBorder).frame(width: 260)
                            Text("Jeton (facultatif) :")
                            SecureField("", text: $modele.jetonSessionAws).textFieldStyle(.roundedBorder).frame(width: 120)
                            Button("Effacer") { modele.effacerClesAws() }
                                .disabled(modele.idCleAws.isEmpty && modele.cleSecreteAws.isEmpty)
                        } else {
                            Text("Profil aws :")
                            TextField("défaut", text: $modele.profilAws).textFieldStyle(.roundedBorder).frame(width: 160)
                        }
                    }
                    .font(.callout)
                    .gridCellColumns(2)
                }
            }
            GridRow {
                Color.clear.frame(width: 0, height: 0)
                HStack(spacing: 14) {
                    Button(action: { modele.lancer() }) {
                        Text("Lancer le rapprochement").frame(minWidth: 180)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(modele.enCours)
                    Button("Ouvrir le dossier") { modele.ouvrirDossierResultat() }
                        .disabled(modele.dossierResultat == nil)
                    if modele.enCours { ProgressView().controlSize(.small) }
                    Text(modele.resume).foregroundStyle(.secondary)
                }
                .gridCellColumns(2)
            }
        }
    }

    // MARK: Grille des résultats

    private let largeurs: [CGFloat] = [80, 260, 90, 120, 90, 200, 220]

    private var grille: some View {
        VStack(spacing: 0) {
            ligneEntete
            Divider()
            List(modele.resultats) { l in
                ligne(l)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(l.couleur)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { modele.ouvrirLigne(l) }
                    .help(l.detail)
            }
            .listStyle(.plain)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .border(Color(nsColor: .separatorColor))
    }

    private var ligneEntete: some View {
        HStack(spacing: 0) {
            colonne("Date", 0); colonne("Description", 1); colonne("Montant", 2, droite: true); colonne("Fournisseur", 3)
            colonne("Statut", 4); colonne("Source", 5); colonne("Pièce", 6)
            Text("Détail").bold().padding(.horizontal, 6).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
        .padding(.vertical, 4)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func colonne(_ titre: String, _ i: Int, droite: Bool = false) -> some View {
        Text(titre).bold().padding(.horizontal, 6)
            .frame(width: largeurs[i], alignment: droite ? .trailing : .leading)
    }

    private func cellule(_ texte: String, _ i: Int, droite: Bool = false) -> some View {
        Text(texte).lineLimit(1).truncationMode(.tail).padding(.horizontal, 6)
            .frame(width: largeurs[i], alignment: droite ? .trailing : .leading)
    }

    private func ligne(_ l: LigneResultat) -> some View {
        HStack(spacing: 0) {
            cellule(l.date, 0); cellule(l.description, 1); cellule(l.montant, 2, droite: true); cellule(l.fournisseur, 3)
            cellule(l.statut.libelle, 4); cellule(l.source, 5); cellule(l.piece, 6)
            Text(l.detail).lineLimit(1).truncationMode(.tail).padding(.horizontal, 6).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
        .foregroundStyle(.black)
        .padding(.vertical, 3)
    }

    // MARK: Journal

    private var journal: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(modele.journal)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                Color.clear.frame(height: 1).id("fin")
            }
            .background(Color(nsColor: .textBackgroundColor))
            .border(Color(nsColor: .separatorColor))
            .onChange(of: modele.journal) { _ in proxy.scrollTo("fin") }
        }
    }

    // MARK: Dialogues

    private func choisirReleve() {
        let dlg = NSOpenPanel()
        dlg.title = "Relevé de carte de crédit"
        dlg.allowedContentTypes = [UTType(filenameExtension: "ofx"), UTType(filenameExtension: "qfx"),
                                   UTType(filenameExtension: "qbo"), UTType.commaSeparatedText, UTType.plainText].compactMap { $0 }
        dlg.allowsOtherFileTypes = true
        dlg.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        if dlg.runModal() == .OK, let url = dlg.url { modele.cheminReleve = url.path }
    }

    private func choisirSortie() {
        let dlg = NSOpenPanel()
        dlg.title = "Dossier des pièces justificatives"
        dlg.canChooseDirectories = true
        dlg.canChooseFiles = false
        dlg.canCreateDirectories = true
        dlg.directoryURL = URL(fileURLWithPath: modele.dossierSortie)
        if dlg.runModal() == .OK, let url = dlg.url { modele.dossierSortie = url.path }
    }
}
