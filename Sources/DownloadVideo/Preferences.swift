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
              StudioSettingsSection("Session YouTube") {
                Picker(
                  "Navigateur",
                  selection: Binding(
                    get: { model.preferences.youtubeBrowser ?? "" },
                    set: {
                      model.preferences.youtubeBrowser = $0.isEmpty ? nil : $0
                      model.save()
                    }
                  )
                ) {
                  Text("Sans connexion").tag("")
                  ForEach(
                    YouTubeBrowser.allCases.filter {
                      $0.application != nil || $0.rawValue == model.preferences.youtubeBrowser
                    }, id: \.self
                  ) { browser in
                    Text(browser.app.name).tag(browser.rawValue)
                  }
                }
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
                FieldLabel("Clé API pour cette session")
                SecureField("Clé API", text: $model.clipKey).textFieldStyle(StudioInput())
              }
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
