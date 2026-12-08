import AppKit
import SwiftUI

@MainActor
final class Workspace: ObservableObject {
  @Published var preferences = Preferences()
  @Published var draft = Draft()
  @Published var operations = [Operation]()
  @Published var progress = [String: ProgressInfo]()
  @Published var metadata = ""
  @Published var versions = [EngineVersion]()
  @Published var notice: String?
  @Published var ready = false
  @Published var clipKey = ""
  @Published var formulaUpdates = [FormulaUpdate]()
  @Published var engineUpdateMessage = ""
  @Published private(set) var checkingEngines = false
  @Published private(set) var upgradingEngines = false
  private var nextEngineCheck = Date.distantPast
  var pendingFormulas: [String] { formulaUpdates.filter(\.available).map(\.name) }
  var canUpgrade: Bool {
    !checkingEngines && !upgradingEngines && !operations.contains(where: \.active)
      && !pendingFormulas.isEmpty
  }
  private let engine = Engine()
  private var running = Set<String>(), stopping = Set<String>(), queue = [String]()
  private var analysis: Task<Void, Never>?, analysisID: String?, analyzedTitle = ""
  private var closing = false, loading = false
  private var delayedSave: Task<Void, Never>?
  private var profileURL: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent(Bundle.main.bundleIdentifier ?? "fr.arnaudgct.downloadvideo")
      .appendingPathComponent("workspace.json")
  }
  var links: [String] { SourceLinks.parse(draft.text) }
  var selected: [String] { links.filter { draft.rows[$0]?.selected != false } }
  var recent: [Operation] {
    operations.filter(\.active) + operations.filter { !$0.active }.prefix(4)
  }

  func load() async {
    guard !loading, !ready else { return }
    loading = true
    defer { loading = false }
    do {
      let profile: Profile
      if FileManager.default.fileExists(atPath: profileURL.path) {
        profile = try JSONDecoder().decode(Profile.self, from: Data(contentsOf: profileURL))
      } else {
        profile = try await engine.request(Profile.self, ["action": "previousProfile"])
      }
      preferences = profile.preferences ?? Preferences()
      preferences.options = preferences.options.forDownload
      draft = profile.draft ?? Draft()
      for url in Array(draft.rows.keys) {
        if let options = draft.rows[url]?.options { draft.rows[url]?.options = options.forDownload }
      }
      operations = preferences.keep ? (profile.history ?? []) : []
      for i in operations.indices where operations[i].active {
        operations[i].state = "interrupted"
        operations[i].stage = "Interrompu à la fermeture"
      }
      ready = true
      updateDraft(draft.text)
      save()
      await refreshAvailability()
    } catch { notice = "Lecture du profil impossible. " + error.localizedDescription }
  }
  func save() {
    delayedSave?.cancel()
    guard ready else { return }
    do {
      let profile = Profile(
        preferences: preferences, draft: draft,
        history: preferences.keep ? operations.filter { $0.sessionOnly != true } : [])
      try FileManager.default.createDirectory(
        at: profileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(profile).write(to: profileURL, options: .atomic)
    } catch { notice = "Enregistrement du profil impossible. " + error.localizedDescription }
  }
  func updateDraft(_ text: String) {
    draft.text = text
    let urls = links
    draft.rows = Dictionary(uniqueKeysWithValues: urls.map { ($0, draft.rows[$0] ?? DraftRow()) })
    if let one = urls.first, urls.count == 1 { draft.rows[one]?.selected = true }
    analysis?.cancel()
    if let id = analysisID { engine.cancel(id) }
    analysisID = nil
    analyzedTitle = ""
    metadata = ""
    delayedSave?.cancel()
    delayedSave = Task {
      try? await Task.sleep(nanoseconds: 160_000_000)
      if !Task.isCancelled { self.save() }
    }
    guard !upgradingEngines, running.isEmpty, urls.count == 1, let url = urls.first else { return }
    let id = UUID().uuidString
    analysisID = id
    metadata = "Analyse du lien…"
    analysis = Task {
      do {
        try await Task.sleep(nanoseconds: 380_000_000)
        struct Metadata: Decodable {
          let title: String?
          let creator: String?
          let duration: Double?
        }
        let info = try await engine.request(
          Metadata.self, ["action": "analyze", "url": url, "key": clipKey], id: id)
        guard analysisID == id else { return }
        analyzedTitle = info.title ?? ""
        metadata = [info.title, info.creator, info.duration.map { "\(Int($0)) s" }].compactMap {
          $0
        }.joined(separator: " · ")
      } catch { if analysisID == id && !Task.isCancelled { metadata = error.localizedDescription } }
    }
  }
  func toggle(_ url: String) {
    draft.rows[url, default: DraftRow()].selected.toggle()
    save()
  }
  func toggleAll() {
    let include = selected.count != links.count
    for url in links { draft.rows[url]?.selected = include }
    save()
  }
  var visibleOptions: Options {
    if links.count == 1, let url = links.first, let options = draft.rows[url]?.options {
      return options
    }
    return preferences.options
  }
  func changeVisibleOptions(_ options: Options) {
    if links.count == 1, let url = links.first, draft.rows[url]?.options != nil {
      draft.rows[url]?.options = options
    } else {
      preferences.options = options
    }
    save()
  }
  func launch() {
    guard ready, !closing, !upgradingEngines, !selected.isEmpty else { return }
    let entries = selected.map {
      Operation(
        url: $0, title: links.count == 1 ? analyzedTitle : "",
        directory: preferences.directory,
        options: (draft.rows[$0]?.options ?? preferences.options).forDownload,
        sessionOnly: !preferences.keep)
    }
    operations.insert(contentsOf: entries, at: 0)
    queue.append(contentsOf: entries.map(\.id))
    updateDraft("")
    save()
    pump()
  }
  func retry(_ id: String, url: String? = nil, directory: String? = nil, options: Options? = nil) {
    guard !upgradingEngines, let i = index(id), !operations[i].active else { return }
    if let url {
      operations[i].url = url
      operations[i].title = ""
    }
    if let directory { operations[i].directory = directory }
    operations[i].options = (options ?? operations[i].options).forDownload
    operations[i].sessionOnly = !preferences.keep
    operations[i].state = "waiting"
    operations[i].stage = "En attente"
    operations[i].error = nil
    operations[i].result = nil
    operations[i].available = nil
    queue.append(id)
    save()
    pump()
  }
  private func index(_ id: String) -> Int? { operations.firstIndex { $0.id == id } }
  private func pump() {
    while !closing && running.count < 3 && !queue.isEmpty {
      let id = queue.removeFirst()
      guard let i = index(id), operations[i].state == "waiting" else { continue }
      running.insert(id)
      operations[i].state = "running"
      operations[i].stage = "Analyse"
      let entry = operations[i]
      Task { await execute(entry) }
    }
  }
  private func execute(_ entry: Operation) async {
    let id = entry.id
    defer {
      running.remove(id)
      stopping.remove(id)
      progress[id] = nil
      save()
      pump()
    }
    do {
      if stopping.contains(id) || closing {
        throw Problem(message: "Arrêt demandé.", stopped: true)
      }
      let options = try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry.options))
      let media = try await engine.request(
        Media.self,
        [
          "action": "download", "id": id, "url": entry.url, "directory": entry.directory,
          "options": options, "key": clipKey,
        ].merging(preferences.youtubeSession) { _, value in value }, id: id
      ) { [weak self] event in
        guard let self, let i = self.index(id), self.operations[i].state == "running" else {
          return
        }
        self.operations[i].stage = event.stage
        self.progress[id] = event.info
        if let title = event.info?.title { self.operations[i].title = title }
      }
      guard let i = index(id) else { return }
      operations[i].result = media
      operations[i].available = true
      operations[i].state = "done"
      operations[i].stage = "Fichier disponible"
      if let title = media.title, !title.isEmpty { operations[i].title = title }
    } catch {
      guard let i = index(id) else { return }
      let problem = error as? Problem ?? Problem(message: error.localizedDescription)
      operations[i].error = problem
      operations[i].state =
        closing ? "interrupted" : (problem.stopped == true ? "stopped" : "error")
      operations[i].stage = problem.stage ?? "Téléchargement"
    }
  }
  func cancel(_ entry: Operation) {
    guard let i = index(entry.id) else { return }
    if entry.state == "waiting" {
      queue.removeAll { $0 == entry.id }
      operations[i].state = "stopped"
      save()
    } else {
      stopping.insert(entry.id)
      engine.cancel(entry.id)
    }
  }
  func shutdown() {
    closing = true
    analysis?.cancel()
    engine.stopAll()
    save()
  }
  func refreshAvailability() async {
    let entries = operations.compactMap { op in op.result.map { (op.id, $0) } }
    guard !entries.isEmpty else { return }
    do {
      let files: [[Any]] = entries.map { [$0.1.path, $0.1.fingerprint as Any? ?? NSNull()] }
      let flags = try await engine.request([Bool].self, ["action": "availability", "files": files])
      for ((id, media), flag) in zip(entries, flags) {
        if let i = index(id), operations[i].result?.path == media.path,
          operations[i].available != flag
        {
          operations[i].available = flag
        }
      }
    } catch { notice = error.localizedDescription }
  }
  func reveal(_ op: Operation) async {
    guard let media = op.result else { return }
    do {
      let files: [[Any]] = [[media.path, media.fingerprint as Any? ?? NSNull()]]
      let flags = try await engine.request([Bool].self, ["action": "availability", "files": files])
      guard let i = index(op.id), operations[i].result?.path == media.path else { return }
      operations[i].available = flags.first == true
      guard flags.first == true else {
        notice = "Fichier déplacé ou supprimé."
        return
      }
      NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: media.path)])
    } catch { notice = error.localizedDescription }
  }
  func chooseFolder(_ initial: String) -> String? {
    let panel = NSOpenPanel()
    panel.title = "Dossier de destination"
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.directoryURL = URL(fileURLWithPath: initial)
    return panel.runModal() == .OK ? panel.url?.path : nil
  }
  func clear() {
    operations.removeAll { !$0.active }
    save()
  }
  func setKeep(_ value: Bool) {
    preferences.keep = value
    if !value {
      operations.removeAll { !$0.active }
      for i in operations.indices { operations[i].sessionOnly = true }
    }
    save()
  }
  func getVersions() async {
    do { versions = try await engine.request([EngineVersion].self, ["action": "versions"]) } catch {
      notice = error.localizedDescription
    }
  }
  func checkEngines(manual: Bool) async {
    guard !checkingEngines, !upgradingEngines, manual || Date() >= nextEngineCheck else { return }
    checkingEngines = true
    defer { checkingEngines = false }
    await refreshEngineCatalog()
  }
  private func refreshEngineCatalog() async {
    do {
      versions = try await engine.request([EngineVersion].self, ["action": "versions"])
      formulaUpdates = try await FormulaUpdate.inspect(versions)
      nextEngineCheck = Date().addingTimeInterval(6 * 3600)
      engineUpdateMessage =
        pendingFormulas.isEmpty
        ? "Les moteurs Homebrew installés sont à jour."
        : "Mise à jour disponible pour " + pendingFormulas.joined(separator: ", ") + "."
    } catch {
      formulaUpdates = []
      nextEngineCheck = Date().addingTimeInterval(600)
      engineUpdateMessage = "Vérification indisponible. " + error.localizedDescription
    }
  }
  func upgradeEngines() async {
    guard canUpgrade else { return }
    let packages = pendingFormulas
    upgradingEngines = true
    defer {
      upgradingEngines = false
      updateDraft(draft.text)
    }
    analysis?.cancel()
    if let id = analysisID {
      engine.cancel(id)
      analysisID = nil
    }
    engineUpdateMessage = "Installation avec Homebrew…"
    do {
      _ = try await engine.request(Bool.self, ["action": "upgradeEngines", "packages": packages])
      await refreshEngineCatalog()
    } catch {
      let message = error.localizedDescription
      await refreshEngineCatalog()
      engineUpdateMessage = message + " " + engineUpdateMessage
    }
  }
  func oldProfile() async -> OldProfile? {
    do { return try await engine.request(OldProfile.self, ["action": "legacy"]) } catch {
      notice = error.localizedDescription
      return nil
    }
  }
  func importOld(_ profile: OldProfile) {
    if let path = profile.directory, !path.isEmpty { preferences.directory = path }
    setKeep(preferences.keep && profile.keep)
    var known = Set(operations.map(\.id))
    if preferences.keep {
      for old in profile.tasks {
        guard let id = old.id, let url = old.url, !SourceLinks.parse(url).isEmpty,
          known.insert("legacy-" + id).inserted
        else { continue }
        var opts = Options()
        if old.mode == "audio" {
          opts.mode = "audio"
          if let f = old.format, ["m4a", "wav", "mp3"].contains(f) { opts.audio = f }
        }
        if old.videoContainer == "mov" { opts.container = "mov" }
        if let q = old.quality, ["best", "2160", "1080", "720", "480"].contains(q) {
          opts.quality = q
        }
        let done = old.state == "complete" && !(old.outputPath ?? "").isEmpty
        operations.append(
          Operation(
            id: "legacy-" + id, url: url, title: old.title ?? "",
            directory: old.outputDir ?? preferences.directory,
            options: opts, state: done ? "done" : (old.state == "error" ? "error" : "interrupted"),
            stage: "Ancien téléchargement",
            result: done ? old.outputPath.map { Media(path: $0) } : nil, legacy: true))
      }
    }
    save()
    Task { await refreshAvailability() }
  }
}
