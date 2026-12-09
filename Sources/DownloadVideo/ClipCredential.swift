import Foundation
import Security

struct ClipCredential {
  let service: String
  init(service: String = (Bundle.main.bundleIdentifier ?? "fr.arnaudgct.downloadvideo") + ".clip-cafe") {
    self.service = service
  }

  private var query: [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
     kSecAttrAccount as String: "api.clip.cafe"]
  }

  private func check(_ status: OSStatus) throws {
    guard status != errSecSuccess else { return }
    throw Problem(message: "Accès au Trousseau impossible pour Clip Café (\(status)). Vérifie que le Trousseau est déverrouillé.")
  }

  func exists() throws -> Bool {
    let status = SecItemCopyMatching(query as CFDictionary, nil)
    if status == errSecItemNotFound { return false }
    try check(status)
    return true
  }

  func key(for address: String) throws -> String {
    guard let host = URL(string: address)?.host?.lowercased(),
      ["clip.cafe", "www.clip.cafe"].contains(host) else { return "" }
    var request = query
    request[kSecReturnData as String] = true
    var item: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &item)
    if status == errSecItemNotFound { return "" }
    try check(status)
    guard let bytes = item as? Data, let key = String(data: bytes, encoding: .utf8) else {
      throw Problem(message: "La clé Clip Café est illisible. Remplace-la dans Réglages.")
    }
    return key
  }

  func save(_ input: String) throws {
    let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !key.isEmpty else { throw Problem(message: "Colle ta clé API Clip Café.") }
    let changes = [kSecValueData as String: Data(key.utf8)]
    let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
    if status == errSecItemNotFound {
      var item = query
      item[kSecValueData as String] = Data(key.utf8)
      item[kSecAttrLabel as String] = "DownloadVideo — Clip Café"
      try check(SecItemAdd(item as CFDictionary, nil))
    } else {
      try check(status)
    }
  }

  func remove() throws {
    let status = SecItemDelete(query as CFDictionary)
    if status != errSecItemNotFound { try check(status) }
  }
}
