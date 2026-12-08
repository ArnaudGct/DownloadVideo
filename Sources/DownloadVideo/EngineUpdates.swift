import Foundation

struct FormulaUpdate: Identifiable {
  let name: String
  let installed: String
  let latest: String
  var id: String { name }
  var available: Bool {
    installed.compare(latest, options: .numeric) == .orderedAscending
  }

  static func inspect(_ tools: [EngineVersion]) async throws -> [FormulaUpdate] {
    var rows = [FormulaUpdate]()
    for (name, binary) in [("yt-dlp", "yt-dlp"), ("ffmpeg", "FFmpeg"), ("deno", "Deno")] {
      guard let target = tools.first(where: { $0.name == binary })?.target else { continue }
      let prefix = "/opt/homebrew/Cellar/\(name)/"
      guard target.hasPrefix(prefix),
        let installed = target.dropFirst(prefix.count).split(separator: "/").first
      else { continue }
      let url = URL(string: "https://formulae.brew.sh/api/formula/\(name).json")!
      let (data, response) = try await URLSession.shared.data(
        for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
      guard (response as? HTTPURLResponse)?.statusCode == 200 else {
        throw URLError(.badServerResponse)
      }
      struct Formula: Decodable {
        struct Versions: Decodable { let stable: String }
        let versions: Versions
        let revision: Int
      }
      let formula = try JSONDecoder().decode(Formula.self, from: data)
      let latest = formula.versions.stable + (formula.revision > 0 ? "_\(formula.revision)" : "")
      rows.append(FormulaUpdate(name: name, installed: String(installed), latest: latest))
    }
    guard !rows.isEmpty else {
      throw Problem(message: "Aucun moteur installé avec Homebrew dans /opt/homebrew.")
    }
    return rows
  }
}
