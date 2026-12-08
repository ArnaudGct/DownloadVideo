import AppKit
import SwiftUI

struct MacRelease: Equatable {
  static let repository = "ArnaudGct/DownloadVideo"
  let version: String
  let download: URL

  static func parts(_ value: String) -> [Int]? {
    let components = value.components(separatedBy: ".")
    let numbers = components.compactMap(Int.init)
    guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }),
      numbers.map(String.init) == components
    else { return nil }
    return numbers
  }

  static func parse(_ data: Data) throws -> Self {
    struct Asset: Decodable {
      let name: String
      let size: Int
      let state: String
    }
    struct Release: Decodable {
      let tag_name: String
      let prerelease: Bool
      let draft: Bool
      let assets: [Asset]
    }
    let release = try JSONDecoder().decode(Release.self, from: data)
    let tag = release.tag_name
    let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    guard !release.draft, !release.prerelease, parts(version) != nil else {
      throw URLError(.cannotParseResponse)
    }
    let file = "DownloadVideo-\(version)-macOS-arm64.zip"
    guard
      release.assets.contains(where: { $0.name == file && $0.size > 0 && $0.state == "uploaded" })
    else {
      throw Problem(message: "L’archive macOS de cette version n’est pas encore disponible.")
    }
    return Self(
      version: version,
      download: URL(string: "https://github.com/\(repository)/releases/download/\(tag)/\(file)")!)
  }

  private static func github(_ endpoint: String) async throws -> (Data, Int) {
    var request = URLRequest(
      url: URL(string: "https://api.github.com/repos/\(repository)\(endpoint)")!,
      cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    request.httpShouldHandleCookies = false
    request.setValue("DownloadVideo", forHTTPHeaderField: "User-Agent")
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    return (data, http.statusCode)
  }

  static func latest() async throws -> Self? {
    let (data, status) = try await github("/releases/latest")
    if status == 200 { return try parse(data) }
    guard status == 404 else {
      throw Problem(message: "GitHub a répondu HTTP \(status). Réessaie plus tard.")
    }
    let (_, repositoryStatus) = try await github("")
    if repositoryStatus == 200 { return nil }
    guard repositoryStatus == 404 else { throw URLError(.badServerResponse) }
    return try await privateRelease()
  }

  // gh uses the user's own GitHub session; the app never reads its token.
  private static func privateRelease() async throws -> Self? {
    guard
      let gh = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first(
        where: FileManager.default.isExecutableFile(atPath:))
    else {
      throw Problem(
        message:
          "Dépôt introuvable ou privé. Pour un dépôt privé, connecte la CLI GitHub avec « gh auth login » sur ce Mac."
      )
    }
    return try await Task.detached {
      func api(_ endpoint: String) throws -> (Data, Bool) {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: gh)
        p.arguments = ["api", "--hostname", "github.com", "repos/\(repository)\(endpoint)"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (data, p.terminationStatus == 0)
      }
      let (data, ok) = try api("/releases/latest")
      if ok { return try parse(data) }
      if let error = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        String(describing: error["status"] ?? "") == "404", try api("").1
      {
        return nil
      }
      throw Problem(
        message:
          "La session GitHub de ce Mac ne permet pas de lire les releases du dépôt. Vérifie l’accès avec « gh auth status »."
      )
    }.value
  }
}

enum UpdateNotice: Identifiable {
  case available(MacRelease)
  case current, noRelease
  case failed(String)
  var id: String {
    switch self {
    case .available(let r): return r.version
    case .current: return "current"
    case .noRelease: return "empty"
    case .failed(let reason): return reason
    }
  }
}

@MainActor final class AppUpdates: ObservableObject {
  @Published var notice: UpdateNotice?
  @Published private(set) var checking = false
  let installed: String
  private let load: () async throws -> MacRelease?
  private let defaults: UserDefaults
  private var next = Date.distantPast
  private var manualResult = false
  init(
    installed: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
      as? String ?? "",
    defaults: UserDefaults = .standard,
    load: @escaping () async throws -> MacRelease? = MacRelease.latest
  ) {
    self.installed = installed
    self.defaults = defaults
    self.load = load
  }
  func check(manual: Bool = false) async {
    if checking {
      manualResult = manualResult || manual
      return
    }
    guard manual || (Date() >= next && notice == nil) else { return }
    checking = true
    manualResult = manual
    defer { checking = false }
    do {
      guard let local = MacRelease.parts(installed) else { throw URLError(.cannotParseResponse) }
      let release = try await load()
      next = Date().addingTimeInterval(6 * 3600)
      guard let release, let remote = MacRelease.parts(release.version) else {
        notice = manualResult ? .noRelease : nil
        return
      }
      if local.lexicographicallyPrecedes(remote) {
        let until = defaults.object(forKey: "deferUntil") as? Date ?? .distantPast
        if manualResult || defaults.string(forKey: "deferVersion") != release.version
          || Date() >= until
        {
          notice = .available(release)
        }
      } else if manualResult {
        notice = .current
      }
    } catch {
      next = Date().addingTimeInterval(600)
      if manualResult { notice = .failed(error.localizedDescription) }
    }
  }
  func later(_ release: MacRelease) {
    defaults.set(release.version, forKey: "deferVersion")
    defaults.set(Date().addingTimeInterval(86400), forKey: "deferUntil")
  }
  func open(_ release: MacRelease) {
    if NSWorkspace.shared.open(release.download) {
      later(release)
    } else {
      notice = .failed("Impossible d’ouvrir le téléchargement dans le navigateur.")
    }
  }
}

struct UpdatePrompt: ViewModifier {
  @ObservedObject var updates: AppUpdates
  func body(content: Content) -> some View {
    content.alert(item: $updates.notice) { notice in
      switch notice {
      case .available(let release):
        return Alert(
          title: Text("Mise à jour de DownloadVideo"),
          message: Text(
            "La version \(release.version) est disponible. Version installée : \(updates.installed)."
          ),
          primaryButton: .default(Text("Télécharger la mise à jour")) { updates.open(release) },
          secondaryButton: .cancel(Text("Plus tard")) { updates.later(release) })
      case .current:
        return Alert(
          title: Text("DownloadVideo est à jour"),
          message: Text("Version installée : \(updates.installed)"))
      case .noRelease: return Alert(title: Text("Aucune version stable disponible"))
      case .failed(let reason):
        return Alert(title: Text("Vérification indisponible"), message: Text(reason))
      }
    }
  }
}
