import Foundation
import Security

/// Le chiavi stanno solo qui: mai nelle note, nelle copie di riserva o nei messaggi d'errore.
enum Keychain {
    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: (Bundle.main.bundleIdentifier ?? "") + ".chiavi", kSecAttrAccount: account]
    }
    static func get(_ account: String) -> String? {
        var q = query(account), out: CFTypeRef?; q[kSecReturnData] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    /// Falso solo se la chiave non c'è: se il portachiavi non risponde (iPhone bloccato) non va chiesta di nuovo.
    static func has(_ account: String) -> Bool { SecItemCopyMatching(query(account) as CFDictionary, nil) != errSecItemNotFound }
    /// Vuoto o nil: la chiave viene tolta.
    static func set(_ value: String?, for account: String) throws {
        let v = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let s: OSStatus
        if v.isEmpty { s = SecItemDelete(query(account) as CFDictionary); if s == errSecItemNotFound { return } } else {
            let new: [CFString: Any] = [kSecValueData: Data(v.utf8), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            let u = SecItemUpdate(query(account) as CFDictionary, new as CFDictionary)
            s = u == errSecItemNotFound ? SecItemAdd(query(account).merging(new) { $1 } as CFDictionary, nil) : u
        }
        guard s == errSecSuccess else { throw KeychainError(status: s) }
    }
}
struct KeychainError: LocalizedError { let status: OSStatus; var errorDescription: String? { "Il portachiavi non ha salvato la chiave (errore \(status))." } }
