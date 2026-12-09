import AppKit

// One Chromium native-messaging request. The browser only allows our extension origin.
func receive() throws -> Bool {
  let input = FileHandle.standardInput
  let prefix = input.readData(ofLength: 4)
  guard prefix.count == 4 else { return false }
  let length = Int(prefix.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian })
  guard (1...65536).contains(length) else { return false }
  let payload = input.readData(ofLength: length)
  guard payload.count == length else { return false }
  let fields = try JSONDecoder().decode([String: String].self, from: payload)
  let source = fields["url"].flatMap(BrowserURL.validated) ?? fields["id"].flatMap(BrowserURL.legacyYouTube)
  guard let source else { return false }
  let app = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
  guard let bundle = Bundle(url: app)?.bundleIdentifier else { return false }
  let fm = FileManager.default
  let folder = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent(bundle).appendingPathComponent("Browser")
  try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  let token = UUID().uuidString
  let request = folder.appendingPathComponent(token)
  try Data(source.utf8).write(to: request, options: .atomic)
  defer { try? fm.removeItem(at: request) }
  if NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty {
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g", app.path]
    open.standardOutput = FileHandle.nullDevice
    try open.run()
    open.waitUntilExit()
    guard open.terminationStatus == 0 else { return false }
  }
  for _ in 0..<50 {
    DistributedNotificationCenter.default().postNotificationName(
      .init(bundle + ".enqueue"), object: token, userInfo: nil, deliverImmediately: true)
    Thread.sleep(forTimeInterval: 0.2)
    if !fm.fileExists(atPath: request.path) { return true }
  }
  return false
}
let reply = try JSONEncoder().encode(["ok": (try? receive()) ?? false])
var count = UInt32(reply.count).littleEndian
FileHandle.standardOutput.write(Data(bytes: &count, count: 4) + reply)
