import Foundation
import Security

public enum KeychainStore {
    private static let service = "com.kenny.linkmydroid.mac"
    private static let legacyService = "com.kenny.linkmydroid"
    private static let pairingAccount = "pairing-record-v1"

    public static func savePairings(_ pairings: PairingList) {
        guard let data = try? JSONEncoder().encode(pairings) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: pairingAccount,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(attrs as CFDictionary, nil)
        if status != errSecSuccess {
            // Fallback to app support with 0600 permissions if keychain is locked/unavailable
            saveFallback(data)
        }
    }

    public static func loadPairings() -> PairingList? {
        if let rec = loadFromKeychain(service: service) {
            return rec
        }
        if let data = loadFallback(),
           let rec = try? JSONDecoder().decode(PairingList.self, from: data) {
            savePairings(rec)
            return rec
        }
        if let legacy = loadFromKeychain(service: legacyService) {
            savePairings(legacy)
            return legacy
        }
        return nil
    }

    private static func loadFromKeychain(service svc: String) -> PairingList? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: svc,
            kSecAttrAccount as String: pairingAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data,
           let rec = try? JSONDecoder().decode(PairingList.self, from: data) {
            return rec
        }
        return nil
    }

    public static func clearPairing() {
        for svc in [service, legacyService] {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: svc,
                kSecAttrAccount as String: pairingAccount,
            ]
            SecItemDelete(query as CFDictionary)
        }
        try? FileManager.default.removeItem(at: fallbackURL())
    }

    private static func fallbackURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("LinkMyDroid", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("pairing.json")
    }

    private static func saveFallback(_ data: Data) {
        let url = fallbackURL()
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func loadFallback() -> Data? {
        try? Data(contentsOf: fallbackURL())
    }
}
