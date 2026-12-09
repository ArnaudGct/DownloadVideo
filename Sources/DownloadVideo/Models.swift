import Foundation
import Darwin

struct Options: Codable, Equatable {
  var mode = "edit"
  var container = "mp4"
  var quality = "best"
  var audio = "wav"
  var codec: String?
  var videoCodec: String { codec ?? "h264" }
  static func codecName(_ value: String) -> String {
    ["h264": "H.264", "hevc": "HEVC", "vp9": "VP9", "av1": "AV1"][value] ?? value
  }
  // Historical records keep their original codec. New jobs always use the editing format.
  var forDownload: Options {
    var value = self
    value.mode = mode == "audio" ? "audio" : "edit"
    value.container = ["mp4", "mov", "mkv"].contains(container) ? container : "mp4"
    value.codec = nil
    return value
  }
  var label: String {
    switch mode {
    case "audio": return "Audio · " + audio.uppercased()
    case "source": return "Pistes d’origine · MKV"
    default:
      return container.uppercased() + " · " + Self.codecName(videoCodec)
        + (container == "webm" ? " / Opus" : " / AAC")
    }
  }
}
struct Preferences: Codable {
  var directory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path
  var options = Options()
  var keep = true
  var youtubeBrowser: String?
  var youtubeCookiesFile: String?
  var youtubeSession: [String: String] {
    var session = ["browser": youtubeBrowser ?? ""]
    if youtubeBrowser == "chrome", let youtubeCookiesFile {
      session["youtubeCookiesFile"] = youtubeCookiesFile
    }
    return session
  }
}
struct DraftRow: Codable {
  var selected = true
  var options: Options?
}
struct Draft: Codable {
  var text = ""
  var rows: [String: DraftRow] = [:]
}
struct MediaDrop: Codable, Equatable {
  let date: Date
  let application: String?

  var label: String {
    guard let application else { return "Fichier déposé" }
    return application == "Finder" ? "Déposé dans le Finder" : "Déposé dans " + application
  }
  var clearLabel: String { application.map { "Effacer le repère " + $0 } ?? "Effacer le repère de dépôt" }

  static func name(identifier: String?, localizedName: String?) -> String? {
    let id = identifier?.lowercased() ?? ""
    if id.range(of: #"^com\.adobe\.premierepro(?:beta)?(?:\.[0-9]+)?$"#, options: .regularExpression) != nil {
      return "Premiere Pro"
    }
    if id.range(of: #"^com\.adobe\.aftereffects(?:beta)?(?:\.application)?(?:\.[0-9]+)?$"#, options: .regularExpression) != nil {
      return "After Effects"
    }
    let name = localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
    return name?.isEmpty == false ? name : nil
  }
}

struct Media: Codable {
  var path: String
  var fingerprint: String?
  var title: String?
  var width: Int?
  var height: Int?
  var duration: Double?
  var video: String?
  var audio: String?
  var sourceVideo: String?
  var videoProcessing: String?
  // Older profiles only recorded drops accepted by Premiere Pro.
  private(set) var premiereDropDate: Date? = nil
  private(set) var lastDrop: MediaDrop? = nil
  var drop: MediaDrop? {
    get { lastDrop ?? premiereDropDate.map { MediaDrop(date: $0, application: "Premiere Pro") } }
    set {
      lastDrop = newValue
      premiereDropDate = nil
    }
  }

  // Match the file identity recorded by the engine before handing its URL to another app.
  var readableDragURL: URL? {
    guard path.hasPrefix("/") else { return nil }
    let url = URL(fileURLWithPath: path)
    var info = stat()
    guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size > 0,
      FileManager.default.isReadableFile(atPath: path) else { return nil }
    if let fingerprint {
      let actual = "\(UInt64(truncatingIfNeeded: info.st_dev))-\(info.st_ino)-\(info.st_size)-\(info.st_mtimespec.tv_nsec)"
      guard actual == fingerprint else { return nil }
    }
    return url
  }
  var summary: String {
    [duration.map(Media.time), video.flatMap { $0.isEmpty ? nil : Options.codecName($0) },
     Self.definition(width, height), audio?.uppercased()]
      .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
  }
  static func definition(_ width: Int?, _ height: Int?) -> String? {
    guard let width, let height, min(width, height) > 0 else { return nil }
    switch min(width, height) {
    case 2160: return "4K"
    case 4320: return "8K"
    case let p: return "\(p)p"
    }
  }
  static func time(_ seconds: Double) -> String {
    let n = Int(max(0, seconds.rounded()))
    return n >= 3600 ? String(format: "%d h %02d min %02d s", n/3600, n/60%60, n%60)
      : n >= 60 ? String(format: "%d min %02d s", n/60, n%60) : "\(n) s"
  }
}
struct Problem: Codable, Error, LocalizedError {
  var message: String
  var diagnostic: String?
  var stage: String?
  var stopped: Bool?
  var limit: YouTubeLimit?
  var retryAfter: String?
  var errorDescription: String? { message }
}
struct ProgressInfo: Decodable {
  var title: String?
  var duration: Double?
  var width: Int?
  var height: Int?
  var creator: String?
  var percent: Double?
  var bytes: Double?
  var total: Double?
  var estimate: Double?
  var speed: Double?
  var eta: Double?
  var fraction: Double? {
    if let percent { return min(1, max(0, percent)) }
    guard let bytes, let goal = total ?? estimate, goal > 0 else { return nil }
    return max(0, min(1, bytes / goal))
  }
  var summary: String {
    var parts = [String]()
    if let fraction { parts.append("\(Int(fraction * 100)) %") }
    if fraction == nil, let bytes { parts.append(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) }
    if let speed, speed > 0 {
      parts.append(ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file) + "/s")
    }
    if let eta, eta >= 0 { parts.append("Reste " + Media.time(eta)) }
    return parts.joined(separator: " · ")
  }
}
struct Operation: Identifiable, Codable {
  var id = UUID().uuidString
  var url: String
  var title: String = ""
  var directory: String
  var options: Options
  var state = "waiting"
  var stage = "En attente"
  var result: Media?
  var error: Problem?
  var previousError: Problem?
  var completed: Double?
  var date: Date? { (completed ?? created).map { Date(timeIntervalSince1970: $0 / 1000) } }
  var dateText: String? {
    guard let date else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "fr_FR")
    formatter.dateFormat = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
      ? "d MMMM 'à' HH'h'mm" : "d MMMM yyyy 'à' HH'h'mm"
    return formatter.string(from: date)
  }
  func section(at now: Date, calendar: Calendar = .current) -> String {
    if active { return "En cours" }
    guard let date else { return "Sans date" }
    if now.timeIntervalSince(date) < 3600 { return "Dernière heure" }
    if calendar.isDate(date, inSameDayAs: now) { return "Aujourd’hui" }
    let start = calendar.startOfDay(for: now)
    if date >= calendar.date(byAdding: .day, value: -1, to: start)! { return "Hier" }
    if date >= calendar.date(byAdding: .day, value: -6, to: start)! { return "7 derniers jours" }
    return "Plus anciens"
  }
  var legacy: Bool?
  var sessionOnly: Bool?
  var available: Bool?
  var created: Double? = Date().timeIntervalSince1970 * 1000
  var active: Bool { state == "waiting" || state == "running" }
  var label: String { title.isEmpty ? url : title }
  var status: String {
    switch state {
    case "done":
      return available == false
        ? "Fichier déplacé ou supprimé"
        : (legacy == true ? "Fichier importé" : "Fichier disponible")
    case "error": return "Échec · " + stage
    case "stopped": return "Arrêté"
    case "interrupted": return "Interrompu"
    default: return stage
    }
  }
}
enum YouTubeLimit: String, Codable { case rate, verification }

struct YouTubePause: Codable {
  let reason: YouTubeLimit
  let until: Date?

  init(reason: YouTubeLimit, retryAfter: String?, now: Date = Date()) {
    self.reason = reason
    guard reason == .rate else {
      until = nil
      return
    }
    let minimum = now.addingTimeInterval(3600)
    if let retryAfter, let seconds = UInt32(retryAfter) {
      until = max(minimum, now.addingTimeInterval(Double(seconds)))
    } else if let retryAfter {
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = TimeZone(secondsFromGMT: 0)
      formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
      until = max(minimum, formatter.date(from: retryAfter) ?? minimum)
    } else {
      until = minimum
    }
  }
}

struct Profile: Codable {
  var preferences: Preferences?
  var draft: Draft?
  var history: [Operation]?
  var pendingIDs: [String]?
  var youtubePause: YouTubePause?
}
struct EngineVersion: Decodable, Identifiable {
  let target: String?
  let name: String
  let path: String
  let version: String?
  var id: String { name }
}
struct OldEntry: Decodable {
  var id: String?
  var url: String?
  var title: String?
  var directory: String?
  var outputDir: String?
  var outputPath: String?
  var mode: String?
  var format: String?
  var quality: String?
  var videoContainer: String?
  var state: String?
}
struct OldProfile: Decodable {
  let keep: Bool
  let directory: String?
  let tasks: [OldEntry]
}

enum SourceLinks {
  private static let regex = try! NSRegularExpression(
    pattern: #"https?://[^\s<>"`«»“”]+"#, options: .caseInsensitive)
  static func isYouTube(_ source: String) -> Bool {
    guard let host = URLComponents(string: source)?.host?.lowercased() else { return false }
    return host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com")
      || host == "youtube-nocookie.com" || host.hasSuffix(".youtube-nocookie.com")
  }
  static func parse(_ text: String) -> [String] {
    let ns = text as NSString
    var seen = Set<String>()
    var result = [String]()
    for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
      var raw = ns.substring(with: match.range)
      let start = match.range.location
      let end = NSMaxRange(match.range)
      let before = start > 0 ? ns.substring(with: NSRange(location: start - 1, length: 1)) : ""
      let after = end < ns.length ? ns.substring(with: NSRange(location: end, length: 1)) : ""
      if !(before == "<" && after == ">") {
        var round = 0
        var square = 0
        var wrapped = false
        for i in raw.indices {
          switch raw[i] {
          case "(": round += 1
          case ")": round -= 1
          case "[": square += 1
          case "]": square -= 1
          default: break
          }
          if round < 0 || square < 0 {
            raw = String(raw[..<i])
            wrapped = true
            break
          }
        }
        if !wrapped { while let last = raw.last, ".,!;:…。，".contains(last) { raw.removeLast() } }
        if ["'", "‘"].contains(before), let last = raw.last, "'’".contains(last) {
          raw.removeLast()
        }
      }
      guard var url = URLComponents(string: raw), let host = url.host?.lowercased(), !host.isEmpty,
        url.user == nil, url.password == nil
      else { continue }
      url.host = host
      url.scheme = url.scheme?.lowercased()
      if (url.scheme == "https" && url.port == 443) || (url.scheme == "http" && url.port == 80) {
        url.port = nil
      }
      if url.path.isEmpty { url.path = "/" }
      guard let source = url.string else { continue }
      if host == "youtu.be", url.path.split(separator: "/").count == 1 {
        let video = String(url.path.dropFirst())
        url.host = "www.youtube.com"
        url.scheme = "https"
        url.path = "/watch"
        url.queryItems = [URLQueryItem(name: "v", value: video)] + (url.queryItems ?? [])
      } else if ["youtube.com", "m.youtube.com"].contains(host), url.path == "/watch" {
        url.host = "www.youtube.com"
      }
      if seen.insert(url.string ?? source).inserted { result.append(source) }
    }
    return result
  }
}
