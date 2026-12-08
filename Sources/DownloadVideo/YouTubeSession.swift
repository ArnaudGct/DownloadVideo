import AppKit

enum YouTubeBrowser: String, CaseIterable {
  case firefox, chrome, brave, edge, chromium, vivaldi
  var app: (name: String, id: String) {
    switch self {
    case .firefox: return ("Firefox", "org.mozilla.firefox")
    case .chrome: return ("Google Chrome", "com.google.Chrome")
    case .brave: return ("Brave", "com.brave.Browser")
    case .edge: return ("Microsoft Edge", "com.microsoft.edgemac")
    case .chromium: return ("Chromium", "org.chromium.Chromium")
    case .vivaldi: return ("Vivaldi", "com.vivaldi.Vivaldi")
    }
  }
  var application: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) }
  static let root = FileManager.default.urls(
    for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent(Bundle.main.bundleIdentifier ?? "fr.arnaudgct.downloadvideo")
    .appendingPathComponent("Sessions YouTube", isDirectory: true)

  @MainActor private static var windows = [Self: NSRunningApplication]()
  @MainActor func openSession() async throws {
    if let running = Self.windows[self], !running.isTerminated {
      running.activate(options: [])
      return
    }
    guard let application else {
      throw Problem(message: "Ce navigateur est indisponible sur ce Mac.")
    }
    let folder = Self.root.appendingPathComponent(rawValue, isDirectory: true)
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let launch = NSWorkspace.OpenConfiguration()
    launch.createsNewApplicationInstance = true
    let site = "https://www.youtube.com/"
    launch.arguments =
      self == .firefox
      ? ["-new-instance", "-profile", folder.path, site]
      : ["--user-data-dir=" + folder.path, "--no-first-run", "--no-default-browser-check", site]
    Self.windows[self] = try await NSWorkspace.shared.openApplication(
      at: application, configuration: launch)
  }
}
