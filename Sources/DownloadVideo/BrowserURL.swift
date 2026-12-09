import Foundation

// Shared by the native messaging host and the app. Never pass arbitrary text to yt-dlp.
enum BrowserURL {
  static func validated(_ raw: String) -> String? {
    guard !raw.isEmpty, raw.utf8.count <= 8192,
      raw.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
      !raw.contains("\\"), let parts = URLComponents(string: raw),
      ["https", "http"].contains(parts.scheme?.lowercased() ?? ""),
      let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
      let url = parts.url else { return nil }
    return url.absoluteString
  }

  static func legacyYouTube(_ id: String) -> String? {
    guard id.utf8.count == 11, id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil
    else { return nil }
    return "https://www.youtube.com/watch?v=" + id
  }
}
