import SwiftUI

struct PreferencesView: View {
  @ObservedObject var model: Workspace
  let show: (Sheet) -> Void
  @EnvironmentObject var updates: AppUpdates
  @AppStorage("automaticEngineChecks") private var automaticEngineChecks = false
  @ViewState private var confirmUpgrade = false
  @ViewState private var section = "Général"
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Text("Réglages").font(Studio.font(30, .semibold)).accessibilityAddTraits(.isHeader)
        VStack(alignment: .leading, spacing: 18) {
          StudioSegments(title: "Réglages", selection: $section, options: [
            SegmentOption("Général", "Général", icon: "slider.horizontal.3"),
            SegmentOption("Widget", "Widget", icon: "rectangle.on.rectangle"),
            SegmentOption("Moteurs", "Moteurs", icon: "cpu"),
          ])
          VStack(alignment: .leading, spacing: 16) {
            if section == "Général" {
              StudioSettingsSection("Téléchargements") {
                FieldLabel("Dossier par défaut")
                DirectoryButton(path: model.preferences.directory) {
                  if let folder = model.chooseFolder(model.preferences.directory) {
                    model.preferences.directory = folder
                    model.save()
                  }
                }
                Toggle(
                  "Conserver l’historique sur ce Mac",
                  isOn: Binding(get: { model.preferences.keep }, set: model.setKeep))
              }
              StudioSettingsSection("Extension du navigateur") {
                Text("Fais un clic droit sur un lien, une adresse sélectionnée ou une vidéo pour l’ajouter à la file. Le bouton Télécharger apparaît aussi sur les lecteurs reconnus.")
                  .fixedSize(horizontal: false, vertical: true)
                Text("Ouvre la page Extensions de Brave ou Chrome, active le mode développeur et charge le dossier Extension sélectionné dans le Finder.")
                  .fixedSize(horizontal: false, vertical: true)
                Button("Configurer Brave et Chrome") {
                  do {
                    let folder = try BrowserBridge.install()
                    NSWorkspace.shared.activateFileViewerSelecting([folder])
                  } catch { model.notice = error.localizedDescription }
                }.buttonStyle(StudioButton(primary: false))
              }
              StudioSettingsSection("Session YouTube") {
                FieldLabel("Navigateur")
                ValueChoice(prompt: "Rechercher un navigateur", icon: "globe",
                  selection: Binding(
                    get: { model.preferences.youtubeBrowser ?? "" },
                    set: { value in
                      model.preferences.youtubeBrowser = value.isEmpty ? nil : value
                      model.save()
                    }),
                  values: [""] + YouTubeBrowser.allCases.filter {
                    $0.application != nil || $0.rawValue == model.preferences.youtubeBrowser
                  }.map(\.rawValue),
                  name: { YouTubeBrowser(rawValue: $0)?.app.name ?? "Sans connexion" })
                if let browser = YouTubeBrowser(rawValue: model.preferences.youtubeBrowser ?? "") {
                  Text(
                    "Les vidéos démarrent sans connexion. Si une vidéo publique demande un compte, DownloadVideo utilise la session choisie ici."
                  )
                  .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                  Button("Ouvrir la session YouTube") {
                    Task {
                      do { try await browser.openSession() } catch {
                        model.notice = error.localizedDescription
                      }
                    }
                  }.buttonStyle(StudioButton(primary: false))
                  if browser == .chrome {
                    FieldLabel("Cookies YouTube")
                    Text(model.preferences.youtubeCookiesFile.map {
                      URL(fileURLWithPath: $0).lastPathComponent
                    } ?? "Profil Chrome dédié").foregroundStyle(.secondary)
                    HStack {
                      Button("Choisir un fichier…") {
                        let panel = NSOpenPanel()
                        panel.title = "Fichier de cookies YouTube au format Netscape"
                        panel.canChooseDirectories = false
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK, let file = panel.url {
                          model.preferences.youtubeCookiesFile = file.path
                          model.save()
                        }
                      }
                      if model.preferences.youtubeCookiesFile != nil {
                        Button("Revenir au profil Chrome") {
                          model.preferences.youtubeCookiesFile = nil
                          model.save()
                        }
                      }
                    }.buttonStyle(StudioButton(primary: false))
                  }
                }
              }
              StudioSettingsSection("Mises à jour de DownloadVideo") {
                Text("Version installée : " + updates.installed)
                Button(updates.checking ? "Vérification…" : "Rechercher les mises à jour") {
                  Task { await updates.check(manual: true) }
                }.buttonStyle(StudioButton(primary: false)).disabled(updates.checking)
              }
              StudioSettingsSection("RemuxFast") {
                Button("Importer depuis RemuxFast…") {
                  Task { if let old = await model.oldProfile() { show(.legacy(old)) } }
                }.buttonStyle(StudioButton(primary: false))
              }
              StudioSettingsSection("Clip Café") {
                ClipCredentialView(credential: model.clipCredential)
              }
            } else if section == "Widget" {
              WidgetPreferences(model: model)
            } else {
              StudioSettingsSection("Moteurs sur ce Mac") {
                if model.versions.isEmpty { ProgressView() }
                ForEach(model.versions) { tool in
                  VStack(alignment: .leading, spacing: 4) {
                    Text(
                      tool.name + " · "
                        + (tool.version?.components(separatedBy: " Copyright").first
                          ?? "Introuvable")
                    ).font(
                      Studio.font(14, .medium))
                    Text(tool.path).font(Studio.font(13)).foregroundStyle(.secondary).textSelection(
                      .enabled)
                  }
                }
              }.task { await model.getVersions() }
              StudioSettingsSection("Mises à jour des moteurs") {
                Text(
                  "Homebrew gère yt-dlp, FFmpeg et Deno. ffprobe est fourni avec FFmpeg. L’installation se lance à ta demande."
                ).fixedSize(horizontal: false, vertical: true)
                Toggle(
                  "Vérifier automatiquement toutes les 6 heures d’utilisation",
                  isOn: $automaticEngineChecks)
                ForEach(model.formulaUpdates.filter(\.available)) { row in
                  Text(row.name + " · " + row.installed + " → " + row.latest)
                }
                if !model.engineUpdateMessage.isEmpty {
                  Text(model.engineUpdateMessage).foregroundStyle(.secondary)
                }
                HStack {
                  Button(model.checkingEngines ? "Vérification…" : "Vérifier les moteurs") {
                    Task { await model.checkEngines(manual: true) }
                  }
                  .disabled(model.checkingEngines || model.upgradingEngines)
                  if !model.pendingFormulas.isEmpty {
                    Button("Mettre à jour les moteurs…") { confirmUpgrade = true }.disabled(
                      !model.canUpgrade)
                  }
                }.buttonStyle(StudioButton(primary: false))
              }.alert("Mettre à jour les moteurs ?", isPresented: $confirmUpgrade) {
                Button("Annuler", role: .cancel) {}
                Button("Installer") { Task { await model.upgradeEngines() } }
              } message: {
                Text(
                  "Homebrew mettra à jour " + model.pendingFormulas.joined(separator: ", ")
                    + " et les dépendances nécessaires sur ce Mac.")
              }
            }
          }
        }
      }.frame(maxWidth: .infinity, alignment: .leading).padding(26)
    }.toggleStyle(.switch)
  }
}

struct StudioSettingsSection<Content: View>: View {
  let title: String
  @ViewBuilder let content: Content
  init(_ title: String, @ViewBuilder content: () -> Content) {
    self.title = title
    self.content = content()
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.headline).accessibilityAddTraits(.isHeader)
      VStack(alignment: .leading, spacing: 12) { content }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }
  }
}

private struct WidgetPreferences: View {
  @ObservedObject var model: Workspace
  var body: some View {
    StudioSettingsSection("Affichage") {
      Toggle("Afficher le widget à la fin du téléchargement", isOn: $model.widgetSettings.enabled)
      Divider()
      VStack(alignment: .leading, spacing: 8) {
        FieldLabel("Durée d’affichage")
        ValueChoice(prompt: "Rechercher une durée", icon: "timer",
          selection: $model.widgetSettings.seconds, values: WidgetSettings.durations,
          name: WidgetSettings.label)
        Text(model.widgetSettings.seconds == 0
          ? "Les fichiers restent à l’écran sans limite de temps."
          : "Le widget reste visible tant que tu le survoles ou que tu fais glisser un fichier.")
          .font(Studio.font(13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }.disabled(!model.widgetSettings.enabled)
    }
    StudioSettingsSection("Glisser-déposer") {
      Toggle("Masquer le fichier après un dépôt accepté par une application",
        isOn: $model.widgetSettings.hideAfterDrop)
      Text(model.widgetSettings.hideAfterDrop ? "Les autres fichiers restent visibles. Le widget se ferme après le dernier dépôt." : "Les fichiers restent visibles après le dépôt.")
        .font(Studio.font(13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }.disabled(!model.widgetSettings.enabled)
    StudioSettingsSection("Position et gestes") {
      Text("Glisse la vignette vers Premiere Pro, After Effects ou une autre application. Double-clique sur la vignette ou le titre pour afficher le fichier dans le Finder. Glisse le titre pour déplacer le widget.")
        .font(Studio.font(14)).fixedSize(horizontal: false, vertical: true)
      Button("Replacer en bas à gauche") { model.resetWidgetPosition() }
        .buttonStyle(StudioButton(primary: false))
    }
  }
}

private struct ClipCredentialView: View {
  let credential: ClipCredential
  @ViewState private var draft = ""
  @ViewState private var saved = false
  @ViewState private var editing = false
  @ViewState private var confirmRemoval = false
  @ViewState private var failure: String?
  private func update(_ change: () throws -> Void) {
    do {
      try change()
      saved = try credential.exists()
      failure = nil
      editing = false
      draft = ""
    } catch { failure = error.localizedDescription }
  }
  private func save() { update { try credential.save(draft) } }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if saved {
        Label("Clé API enregistrée dans le Trousseau", systemImage: "checkmark.circle.fill")
          .foregroundStyle(Studio.link)
      }
      if !saved || editing {
        SecureField(saved ? "Nouvelle clé API" : "Clé API Clip Café", text: $draft)
          .textFieldStyle(StudioInput()).onSubmit(save)
        HStack {
          Button("Enregistrer") { save() }.buttonStyle(StudioButton(primary: true))
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          if saved {
            Button("Annuler") { draft = ""; editing = false; failure = nil }
              .buttonStyle(StudioButton(primary: false))
          }
        }
        Text("La clé est conservée dans le Trousseau de ce Mac et utilisée uniquement pour Clip Café.")
          .font(Studio.font(13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else {
        HStack {
          Button("Remplacer la clé") { editing = true }
          Button("Supprimer…") { confirmRemoval = true }
        }.buttonStyle(StudioButton(primary: false))
      }
      if let failure { Text(failure).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
    }.onAppear { update {} }
      .alert("Supprimer la clé Clip Café du Trousseau ?", isPresented: $confirmRemoval) {
        Button("Annuler", role: .cancel) {}
        Button("Supprimer", role: .destructive) { update { try credential.remove() } }
      }
  }
}
