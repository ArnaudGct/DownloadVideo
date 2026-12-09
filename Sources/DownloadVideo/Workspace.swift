import AppKit
import AVFoundation
import SwiftUI

@MainActor
final class Workspace: ObservableObject {
  @Published var preferences = Preferences()
  @Published var draft = Draft()
  @Published var operations = [Operation]()
  @Published var progress = [String: ProgressInfo]()
  @Published var transferDetails = [String: String]()
  @Published var metadata = ""
  @Published private(set) var youtubePause: YouTubePause?
  private var resumeTimer: Task<Void, Never>?
  @Published var versions = [EngineVersion]()
  @Published private(set) var movingPaths = Set<String>()
  var onMovesFinished: (() -> Void)?
  @Published var notice: String?
  @Published var ready = false
  let clipCredential = ClipCredential()
  @Published var widgetSettings = WidgetSettings() {
    didSet {
      widgetSettings.save()
      widget.settingsChanged()
    }
  }
  var widgetVisible: Bool { widget.isVisible }
  func resetWidgetPosition() { widget.resetPosition() }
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
  private lazy var dock = DockActivity(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
  private lazy var widget = CompletionPanel()
  private func updateDock() {
    let fractions = running.compactMap { progress[$0]?.fraction }
    dock.update(count: running.count + queue.count, progress: fractions.isEmpty ? nil :
      fractions.reduce(0, +) / Double(running.count))
  }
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
    operations.filter(\.active) + operations.filter { !$0.active }.sorted {
      ($0.completed ?? $0.created ?? 0) > ($1.completed ?? $1.created ?? 0)
    }.prefix(4)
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
      let waiting = Set(operations.filter { $0.state == "waiting" }.map(\.id))
      var restored = Set<String>()
      queue = (profile.pendingIDs ?? []).filter { waiting.contains($0) && restored.insert($0).inserted }
      youtubePause = profile.youtubePause
      for i in operations.indices where operations[i].active && !restored.contains(operations[i].id) {
        operations[i].state = "interrupted"
        operations[i].stage = "Interrompu à la fermeture"
      }
      ready = true
      DistributedNotificationCenter.default().addObserver(self, selector: #selector(browserRequest(_:)),
        name: BrowserBridge.notification, object: nil, suspensionBehavior: .deliverImmediately)
      scheduleYouTubeResume()
      pump()
      updateDraft(draft.text)
      save()
      await refreshAvailability()
    } catch { notice = "Lecture du profil impossible. " + error.localizedDescription }
  }
  func save() {
    delayedSave?.cancel()
    guard ready else { return }
    do {
      let history = preferences.keep ? operations.filter { $0.sessionOnly != true } : []
      let savedIDs = Set(history.map(\.id))
      let profile = Profile(
        preferences: preferences, draft: draft, history: history,
        pendingIDs: preferences.keep ? queue.filter(savedIDs.contains) : nil, youtubePause: youtubePause)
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
    guard youtubePause == nil || !SourceLinks.isYouTube(url) else { return }
    let id = UUID().uuidString
    analysisID = id
    metadata = "Analyse du lien…"
    analysis = Task {
      do {
        try await Task.sleep(nanoseconds: 380_000_000)
        struct Metadata: Decodable {
          let title: String?
          let creator: String?
          let requiresAccount: Bool?
          let duration: Double?
        }
        let info = try await engine.request(
          Metadata.self, ["action": "analyze", "url": url, "key": try clipCredential.key(for: url)], id: id)
        guard analysisID == id else { return }
        if info.requiresAccount == true {
          if let browser = YouTubeBrowser(rawValue: preferences.youtubeBrowser ?? "") {
            metadata = "La session " + browser.app.name + " sera utilisée au téléchargement."
          } else {
            metadata = "Cette vidéo demande une connexion. Choisis un navigateur dans Réglages."
          }
          return
        }
        analyzedTitle = info.title ?? ""
        metadata = [info.title, info.creator, info.duration.map(Media.time)].compactMap {
          $0
        }.joined(separator: " · ")
      } catch {
        guard analysisID == id, !Task.isCancelled else { return }
        if SourceLinks.isYouTube(url), let problem = error as? Problem, let limit = problem.limit {
          pauseYouTube(limit, retryAfter: problem.retryAfter)
          metadata = ""
          save()
        } else {
          metadata = error.localizedDescription
        }
      }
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
  func enqueueVideo(_ url: String) -> Bool {
    guard ready, !closing, !upgradingEngines else { return false }
    if operations.contains(where: { $0.active && $0.url == url }) { return true }
    var options = preferences.options.forDownload
    options.mode = "edit"
    let entry = Operation(url: url, directory: preferences.directory, options: options,
      sessionOnly: !preferences.keep)
    operations.insert(entry, at: 0)
    queue.append(entry.id)
    save()
    pump()
    return true
  }
  func launch() {
    guard ready, !closing, !upgradingEngines, !selected.isEmpty else { return }
    let title = links.count == 1 ? analyzedTitle : ""
    let entries = selected.map {
      Operation(
        url: $0, title: title,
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
    guard !upgradingEngines, let i = index(id), !operations[i].active,
      !isMoving(operations[i]) else { return }
    let previous = url == nil || url == operations[i].url ? operations[i].error : nil
    if let url {
      operations[i].url = url
      operations[i].title = ""
    }
    if let directory { operations[i].directory = directory }
    operations[i].options = (options ?? operations[i].options).forDownload
    operations[i].sessionOnly = !preferences.keep
    operations[i].state = "waiting"
    operations[i].stage = "En attente"
    operations[i].previousError = previous
    operations[i].created = Date().timeIntervalSince1970 * 1000
    operations[i].completed = nil
    operations[i].error = nil
    operations[i].result = nil
    operations[i].available = nil
    widget.dismiss(id)
    let retried = operations.remove(at: i)
    operations.insert(retried, at: 0)
    queue.append(id)
    save()
    pump()
  }
  private func index(_ id: String) -> Int? { operations.firstIndex { $0.id == id } }
  private func pauseYouTube(_ limit: YouTubeLimit, retryAfter: String?) {
    youtubePause = YouTubePause(reason: limit, retryAfter: retryAfter)
    scheduleYouTubeResume()
  }
  private func scheduleYouTubeResume() {
    resumeTimer?.cancel()
    guard let until = youtubePause?.until, !closing else { return }
    let delay = until.timeIntervalSinceNow
    if delay <= 0 {
      youtubePause = nil
      return
    }
    resumeTimer = Task { [weak self] in
      do { try await Task.sleep(nanoseconds: UInt64(min(delay, 3600) * 1_000_000_000)) }
      catch { return }
      guard let self, !self.closing else { return }
      self.scheduleYouTubeResume()
      self.save()
      self.pump()
    }
  }
  func resumeAfterVerification() {
    guard youtubePause?.reason == .verification else { return }
    youtubePause = nil
    save()
    pump()
  }
  private func pump() {
    var started = false
    while !closing && running.count < 3 {
      let youtubeBusy = youtubePause != nil || operations.contains {
        running.contains($0.id) && SourceLinks.isYouTube($0.url)
      }
      guard let next = queue.firstIndex(where: { id in
        guard let i = index(id) else { return true }
        return !youtubeBusy || !SourceLinks.isYouTube(operations[i].url)
      }) else { break }
      let id = queue.remove(at: next)
      guard let i = index(id), operations[i].state == "waiting" else { continue }
      running.insert(id)
      operations[i].state = "running"
      operations[i].stage = "Analyse"
      let entry = operations[i]
      started = true
      Task { await execute(entry) }
    }
    updateDock()
    if started { save() }
  }
  private func execute(_ entry: Operation) async {
    let id = entry.id
    defer {
      running.remove(id)
      stopping.remove(id)
      progress[id] = nil
      transferDetails[id] = nil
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
          "options": options, "key": try clipCredential.key(for: entry.url),
        ].merging(preferences.youtubeSession) { _, value in value }, id: id
      ) { [weak self] event in
        guard let self, let i = self.index(id), self.operations[i].state == "running" else {
          return
        }
        self.operations[i].stage = event.stage
        self.progress[id] = event.info
        self.updateDock()
        if let info = event.info, let title = info.title, !title.isEmpty {
          self.operations[i].title = title
          self.transferDetails[id] = [info.creator, info.duration.map(Media.time),
            Media.definition(info.width, info.height)].compactMap { $0 }.joined(separator: " · ")
        }
      }
      guard let i = index(id) else { return }
      operations[i].completed = Date().timeIntervalSince1970 * 1000
      operations[i].result = media
      operations[i].available = true
      operations[i].state = "done"
      operations[i].stage = "Fichier disponible"
      if let title = media.title, !title.isEmpty { operations[i].title = title }
      if !closing { widget.show(id, in: self) }
    } catch {
      guard let i = index(id) else { return }
      let problem = error as? Problem ?? Problem(message: error.localizedDescription)
      if !closing, !stopping.contains(id), SourceLinks.isYouTube(entry.url), let limit = problem.limit {
        operations[i].state = "waiting"
        operations[i].stage = "En attente"
        queue.insert(id, at: 0)
        pauseYouTube(limit, retryAfter: problem.retryAfter)
        return
      }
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
      updateDock()
      operations[i].state = "stopped"
      save()
    } else {
      stopping.insert(entry.id)
      engine.cancel(entry.id)
    }
  }
  func shutdown() {
    closing = true
    resumeTimer?.cancel()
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
  // Read only visible, available older files. Never infer resolution from the requested cap.
  func fillDetails(_ op: Operation) async {
    guard let media = op.result, media.width == nil, op.available == true,
      op.options.mode != "audio", let url = media.readableDragURL else { return }
    let asset = AVURLAsset(url: url)
    guard let track = try? await asset.loadTracks(withMediaType: .video).first,
      let size = try? await track.load(.naturalSize), size.width > 0, size.height > 0 else { return }
    let seconds = try? await asset.load(.duration).seconds
    guard !Task.isCancelled, let i = index(op.id), operations[i].result?.path == media.path,
      operations[i].result?.fingerprint == media.fingerprint else { return }
    operations[i].result?.width = Int(size.width)
    operations[i].result?.height = Int(size.height)
    if let seconds, seconds.isFinite, seconds > 0 { operations[i].result?.duration = seconds }
  }
  func setDrop(_ drop: MediaDrop?, for id: String, media: Media) {
    guard let i = index(id), operations[i].state == "done",
      operations[i].result?.path == media.path, operations[i].result?.fingerprint == media.fingerprint
    else { return }
    operations[i].result?.drop = drop
    if drop != nil && widgetSettings.hideAfterDrop { widget.dismiss(id) }
    save()
  }

  func missingDragFile(_ id: String, media: Media) {
    guard let i = index(id), operations[i].result?.path == media.path,
      operations[i].result?.fingerprint == media.fingerprint else { return }
    operations[i].available = false
    notice = "Le fichier a été déplacé, remplacé ou supprimé."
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
  func isMoving(_ op: Operation) -> Bool {
    op.result.map { movingPaths.contains($0.path) } ?? false
  }

  func changeLocation(_ op: Operation) async {
    guard !closing, let i = index(op.id), operations[i].state == "done",
      let media = operations[i].result, !movingPaths.contains(media.path) else { return }
    guard let source = media.readableDragURL else { missingDragFile(op.id, media: media); return }
    var message = source.lastPathComponent
    if let drop = media.drop {
      message += "\n" + drop.label + ". Si le média apparaît hors ligne après le déplacement, relie-le à son nouvel emplacement."
    }
    guard let folder = chooseFolder(source.deletingLastPathComponent().path,
      title: "Modifier l’emplacement", prompt: "Déplacer", message: message),
      movingPaths.insert(media.path).inserted else { return }
    defer {
      movingPaths.remove(media.path)
      if movingPaths.isEmpty { onMovesFinished?() }
    }
    do {
      let moved = try await engine.request(Media.self, ["action": "moveMedia", "path": media.path,
        "fingerprint": media.fingerprint as Any? ?? NSNull(), "directory": folder])
      for j in operations.indices where operations[j].result?.path == media.path &&
        (operations[j].result?.fingerprint == nil || operations[j].result?.fingerprint == media.fingerprint) {
        operations[j].result?.path = moved.path
        operations[j].result?.fingerprint = moved.fingerprint
        operations[j].directory = URL(fileURLWithPath: moved.path).deletingLastPathComponent().path
        operations[j].available = true
      }
      save()
    } catch {
      notice = error.localizedDescription
      await refreshAvailability()
    }
  }

  func chooseFolder(_ initial: String, title: String = "Dossier de destination",
    prompt: String? = nil, message: String? = nil) -> String? {
    let panel = NSOpenPanel()
    panel.title = title
    if let prompt { panel.prompt = prompt }
    if let message { panel.message = message }
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.directoryURL = URL(fileURLWithPath: initial)
    return panel.runModal() == .OK ? panel.url?.path : nil
  }
  func clear() {
    widget.dismissAll()
    operations.removeAll { !$0.active }
    save()
  }
  func setKeep(_ value: Bool) {
    preferences.keep = value
    if !value {
      widget.dismissAll()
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
      let remaining = pendingFormulas.filter { packages.contains($0) }
      if !remaining.isEmpty {
        engineUpdateMessage = "Homebrew n’a pas encore installé la version annoncée pour "
          + remaining.joined(separator: ", ") + ". Réessaie après l’actualisation de son catalogue."
      }
    } catch {
      let message = error.localizedDescription
      await refreshEngineCatalog()
      engineUpdateMessage = message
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
            result: done ? old.outputPath.map { Media(path: $0) } : nil, legacy: true, created: nil))
      }
    }
    save()
    Task { await refreshAvailability() }
  }
}
