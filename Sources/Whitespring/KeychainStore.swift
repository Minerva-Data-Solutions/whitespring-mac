// The connection kept in the Keychain: only on this Mac (never synchronised), readable after the first unlock.
// INICIAL: the classic keychain. The data-protection keychain needs a provisioning profile, which comes with the
// Developer ID signing (decision 05); then `kSecUseDataProtectionKeychain` can be turned on here.
import Foundation
import Security
import WhitespringKit

struct KeychainStore: SecretStore {
  private var query: [String: Any] {
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.whitespring.desktop", kSecAttrAccount as String: "connection"]
  }

  func load() -> Credentials? {
    var q = query
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
    return try? JSONDecoder().decode(Credentials.self, from: data)
  }

  func save(_ credentials: Credentials) throws {
    let data = try JSONEncoder().encode(credentials)
    let update: [String: Any] = [kSecValueData as String: data]
    var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
    if status == errSecItemNotFound {
      var add = query
      add[kSecValueData as String] = data
      add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      add[kSecAttrSynchronizable as String] = false
      status = SecItemAdd(add as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
  }

  func delete() -> Bool {
    let status = SecItemDelete(query as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
  }
}
