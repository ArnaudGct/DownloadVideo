import Foundation

private func check<T: Equatable>(_ actual: T, _ expected: T, line: UInt = #line) {
  precondition(actual == expected, "Échec du contrôle, ligne \(line)")
}

@main
struct SourceTests {
  static func main() throws {
    for invalid in ["file:///etc/hosts", "javascript:void(0)", "http://", "https://user:pass@example.com/",
      "https://example.com/ a", "https://example.org/\n", "blob:https://example.com/123"] {
      check(BrowserURL.validated(invalid), nil)
    }
    let source = "https://www.dailymotion.com/video/x84sh87?foo=1&bar=2"
    check(BrowserURL.validated(source), source)
    check(BrowserURL.legacyYouTube("abcDe1234-_"), "https://www.youtube.com/watch?v=abcDe1234-_")
    check(BrowserURL.legacyYouTube("invalid"), nil)
    testWidgetSettings()
    testHistoryAndProgress()
    testScriptAndMarkdown()
    try testYouTubeQueue()
    try testVersionOneProfile()
    try testFormatsAndRelease()
    try testMediaDrag()
    print("Liens, dédoublonnage et profil 1.0 validés.")
  }
  static func testWidgetSettings() {
    let suite = "DownloadVideo.WidgetTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var settings = WidgetSettings(defaults: defaults)
    check(settings.enabled, true)
    check(settings.seconds, 0)
    check(settings.hideAfterDrop, true)
    defaults.set(false, forKey: "deliveryWidget")
    check(WidgetSettings(defaults: defaults).enabled, false)
    settings.hideAfterDrop = false
    for seconds in WidgetSettings.durations {
      settings.seconds = seconds
      settings.save(to: defaults)
      check(WidgetSettings(defaults: defaults), settings)
    }
    check(WidgetSettings.label(0), "Illimitée")
    check(WidgetSettings.label(30), "30 secondes")
    check(WidgetSettings.label(120), "2 minutes")
  }

  static func testHistoryAndProgress() {
    check(Media.time(80.1), "1 min 20 s")
    check(Media.time(3599.8), "1 h 00 min 00 s")
    check(Media.definition(2160, 3840), "4K")
    check(Media.definition(1920, 1080), "1080p")
    check(Media.definition(nil, nil), nil)
    check(Media(path: "a", width: 1920, height: 1080, duration: 80, video: "h264", audio: "aac").summary,
      "1 min 20 s · H.264 · 1080p · AAC")
    let calendar = Calendar(identifier: .gregorian)
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 15))!
    var op = Operation(url: "url", directory: "/tmp", options: Options(), created: nil)
    check(op.section(at: now), "En cours")
    op.state = "done"
    check(op.section(at: now), "Sans date")
    for (age, name) in [(0,"Dernière heure"), (3600,"Aujourd’hui"), (86400,"Hier"),
      (172800,"7 derniers jours"), (604800,"Plus anciens")] {
      op.created = (now.timeIntervalSince1970 - Double(age)) * 1000
      check(op.section(at: now, calendar: calendar), name)
    }
    op.completed = now.timeIntervalSince1970 * 1000
    check(op.section(at: now), "Dernière heure")
    check(ProgressInfo(bytes: 50, total: 100).fraction, 0.5)
    check(ProgressInfo(bytes: 40, estimate: 20).fraction, 1)
    check(ProgressInfo(percent: 0.25).fraction, 0.25)
    check(ProgressInfo(bytes: 200).fraction, nil)
  }

  static func testMediaDrag() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("Plan été #1.mp4")
    try Data([1]).write(to: file)
    var media = try JSONDecoder().decode(Media.self, from: JSONEncoder().encode(["path": file.path]))
    check(media.drop, nil)
    check(media.readableDragURL?.path, file.path)
    check(Media(path: dir.path).readableDragURL, nil)
    media.fingerprint = "autre-fichier"
    check(media.readableDragURL, nil)
    let old = Data(#"{"path":"/tmp/test.mp4","premiereDropDate":100}"#.utf8)
    media = try JSONDecoder().decode(Media.self, from: old)
    check(media.drop?.label, "Déposé dans Premiere Pro")
    check(media.drop?.date, Date(timeIntervalSinceReferenceDate: 100))
    for id in ["com.adobe.PremierePro.26", "com.adobe.PremierePro.27", "com.adobe.PremiereProBeta"] {
      check(MediaDrop.name(identifier: id, localizedName: nil), "Premiere Pro")
    }
    for id in ["com.adobe.AfterEffects.application", "com.adobe.AfterEffectsBeta.application"] {
      check(MediaDrop.name(identifier: id, localizedName: "Adobe After Effects 2027"), "After Effects")
    }
    check(MediaDrop.name(identifier: "com.apple.finder", localizedName: "Finder"), "Finder")
    check(MediaDrop.name(identifier: "com.adobe.PremierePro.27.helper", localizedName: nil), nil)
    check(MediaDrop.name(identifier: "com.adobe.AfterEffectsRenderEngine", localizedName: "Render Engine"), "Render Engine")
    check(MediaDrop.name(identifier: nil, localizedName: " "), nil)
    for name in ["After Effects", "Premiere Pro", "DaVinci Resolve"] {
      media.drop = MediaDrop(date: Date(timeIntervalSince1970: 100), application: name)
      let stored = try JSONDecoder().decode(Media.self, from: JSONEncoder().encode(media))
      check(stored.drop, media.drop)
      check(stored.drop?.label, "Déposé dans " + name)
      check(stored.drop?.clearLabel, "Effacer le repère " + name)
    }
    media.drop = MediaDrop(date: Date(), application: nil)
    check(media.drop?.label, "Fichier déposé")
    media.drop = nil
    check(try JSONDecoder().decode(Media.self, from: JSONEncoder().encode(media)).drop, nil)
    try FileManager.default.removeItem(at: file)
    check(Media(path: file.path).readableDragURL, nil)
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
