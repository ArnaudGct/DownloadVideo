import Foundation

private func check<T: Equatable>(_ actual: T, _ expected: T, line: UInt = #line) {
  precondition(actual == expected, "Échec du contrôle, ligne \(line)")
}

@main
struct SourceTests {
  static func main() throws {
    testScriptAndMarkdown()
    try testYouTubeQueue()
    try testVersionOneProfile()
    try testFormatsAndRelease()
    try testPremiereDrag()
    print("Liens, dédoublonnage et profil 1.0 validés.")
  }
  static func testPremiereDrag() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("Plan été #1.mp4")
    try Data([1]).write(to: file)
    var media = try JSONDecoder().decode(Media.self, from: JSONEncoder().encode(["path": file.path]))
    check(media.premiereDropDate, nil)
    check(media.readableDragURL?.path, file.path)
    check(Media(path: dir.path).readableDragURL, nil)
    media.fingerprint = "autre-fichier"
    check(media.readableDragURL, nil)
    media.premiereDropDate = Date(timeIntervalSince1970: 100)
    let stored = try JSONDecoder().decode(Media.self, from: JSONEncoder().encode(media))
    check(stored.premiereDropDate, media.premiereDropDate)
    try FileManager.default.removeItem(at: file)
    check(Media(path: file.path).readableDragURL, nil)
    for id in ["com.adobe.PremierePro.26", "com.adobe.PremierePro.27", "com.adobe.PremiereProBeta"] {
      check(Media.isPremiereApplication(id), true)
    }
    for id in ["com.apple.finder", "com.adobe.MediaEncoder.26", "com.adobe.PremierePro.27.helper"] {
      check(Media.isPremiereApplication(id), false)
    }
  }

  static func testYouTubeQueue() throws {
    let now = Date(timeIntervalSince1970: 0)
    check(YouTubePause(reason: .rate, retryAfter: nil, now: now).until, now.addingTimeInterval(3600))
    check(YouTubePause(reason: .rate, retryAfter: "7200", now: now).until, now.addingTimeInterval(7200))
    check(YouTubePause(reason: .rate, retryAfter: "Thu, 01 Jan 1970 03:00:00 GMT", now: now).until,
          now.addingTimeInterval(10800))
    check(YouTubePause(reason: .verification, retryAfter: nil, now: now).until, nil)
    check(SourceLinks.isYouTube("https://www.youtube.com/watch?v=fixture"), true)
    check(SourceLinks.isYouTube("https://youtu.be/fixture"), true)
    check(SourceLinks.isYouTube("https://youtube.com.example.org/video"), false)
    let ids = (1...46).map { String($0) }
    let backup = Profile(pendingIDs: ids, youtubePause: YouTubePause(reason: .verification, retryAfter: nil))
    let copy = try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(backup))
    check(copy.pendingIDs, ids)
    check(copy.youtubePause?.reason, .verification)
  }
  static func testFormatsAndRelease() throws {
    let old = Data(#"{"mode":"edit","container":"mp4","quality":"best","audio":"wav"}"#.utf8)
    var options = try JSONDecoder().decode(Options.self, from: old)
    check(options.videoCodec, "h264")
    options.container = "webm"
    options.codec = "av1"
    check(options.forDownload.container, "mp4")
    check(options.forDownload.videoCodec, "h264")
    check(options.videoCodec, "av1")
    options.mode = "source"
    options.container = "mkv"
    check(options.forDownload.mode, "edit")
    check(options.forDownload.container, "mkv")
    let release = Data(
      #"{"tag_name":"v1.2.0","draft":false,"prerelease":false,"assets":[{"name":"DownloadVideo-1.2.0-macOS-arm64.zip","size":20,"state":"uploaded"}]}"#
        .utf8)
    let result = try MacRelease.parse(release)
    check(result.version, "1.2.0")
    check(result.download.host, "github.com")
    for value in ["1.2", "1.2.0-beta.1", "01.2.0", "1.-2.0"] { check(MacRelease.parts(value), nil) }
    check(
      FormulaUpdate(name: "yt-dlp", installed: "2026.8.19_1", latest: "2026.12.6").available, true)
    check(FormulaUpdate(name: "ffmpeg", installed: "9.1_2", latest: "9.1").available, false)
  }
  static func testScriptAndMarkdown() {
    check(
      SourceLinks.parse(
        "Plan (https://EXAMPLE.org:443/a). Puis https://example.org/a et [plan](https://b.org/c_(d)) et <https://b.org/q?x=3;>"
      ),
      ["https://example.org/a", "https://b.org/c_(d)", "https://b.org/q?x=3;"])
    check(
      SourceLinks.parse("https://youtu.be/abcd?t=12 https://www.youtube.com/watch?v=abcd&t=12")
        .count, 1)
    check(SourceLinks.parse("https://a.org/?t=12 https://a.org/?t=13").count, 2)
  }
  static func testVersionOneProfile() throws {
    let data = Data(
      #"{"preferences":{"directory":"/Volumes/Film","options":{"mode":"audio","container":"mp4","quality":"720","audio":"wav"},"keep":true},"draft":{"text":"plan","rows":{}},"history":[{"id":"legacy-a","url":"https://example.org/a","title":"Plan","directory":"/Volumes/Film","options":{"mode":"edit","container":"mp4","quality":"best","audio":"wav"},"state":"done","stage":"Fichier importé","result":{"path":"/Volumes/Film/Plan.mp4"},"legacy":true}]}"#
        .utf8)
    let profile = try JSONDecoder().decode(Profile.self, from: data)
    check(profile.history?.first?.result?.path, "/Volumes/Film/Plan.mp4")
    check(profile.preferences?.options.audio, "wav")
    check(profile.draft?.text, "plan")
  }
}
