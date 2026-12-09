import AppKit

enum BrowserBridge {
  static let name = "fr.arnaudgct.downloadvideo"
  static let origin = "chrome-extension://aajbjenenchkijnpkplgpigeloielipp/"
  static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
  static var notification: Notification.Name { .init((Bundle.main.bundleIdentifier ?? name) + ".enqueue") }

  static func install() throws -> URL {
    let fm = FileManager.default
    // On macOS Brave overrides DIR_USER_NATIVE_MESSAGING to Chrome's directory.
    // https://github.com/brave/brave-core/blob/master/app/brave_main_delegate.cc
    let hosts = support.appendingPathComponent("Google/Chrome/NativeMessagingHosts")
    let target = support.appendingPathComponent(name).appendingPathComponent("Extension")
    guard let source = Bundle.main.resourceURL?.appendingPathComponent("Extension"),
      fm.fileExists(atPath: source.appendingPathComponent("manifest.json").path) else {
      throw Problem(message: "Extension absente de cette version.")
    }
    try fm.createDirectory(at: target, withIntermediateDirectories: true)
    // Install the manifest last so all referenced icons and scripts are already present.
    let assets = try fm.contentsOfDirectory(atPath: source.path).filter {
      $0.hasSuffix(".js") || $0.hasSuffix(".png")
    }
    for file in assets + ["manifest.json"] {
      try Data(contentsOf: source.appendingPathComponent(file)).write(to: target.appendingPathComponent(file), options: .atomic)
    }
    let spec: [String: Any] = ["name": name, "description": "DownloadVideo",
      "path": Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/downloadvideo-browser").path,
      "type": "stdio", "allowed_origins": [origin]]
    try fm.createDirectory(at: hosts, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: spec).write(to: hosts.appendingPathComponent(name + ".json"), options: .atomic)
    return target
  }
}

extension Workspace {
  @objc func browserRequest(_ note: Notification) {
    guard let token = note.object as? String, UUID(uuidString: token)?.uuidString == token,
      let bundle = Bundle.main.bundleIdentifier else { return }
    let request = BrowserBridge.support.appendingPathComponent(bundle).appendingPathComponent("Browser")
      .appendingPathComponent(token)
    guard let raw = try? String(contentsOf: request, encoding: .utf8),
      let url = BrowserURL.validated(raw) ?? BrowserURL.legacyYouTube(raw),
      enqueueVideo(url) else { return }
    try? FileManager.default.removeItem(at: request)
  }
}
