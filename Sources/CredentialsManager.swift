import Foundation
import Security
import os

private let credLog = Logger(subsystem: "com.efstatus.app", category: "credentials")

struct Credentials: Codable {
    let accessKey: String
    let secretKey: String
    let serial: String
}

/// Stores API credentials in the login Keychain. Older versions kept them in
/// UserDefaults (a plain-text plist); load() migrates and deletes those once.
enum CredentialsManager {
    private static let service = "com.efstatus.app"
    private static let account = "ecoflow-api"
    /// Build that created the Keychain item. Every release is a different app to the Keychain.
    private static let ownerKey = "keychainItemBuild"
    private static var currentBuild: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?" }
    private static let legacyKeys = ["accessKey", "secretKey", "serial"]

    static func save(_ c: Credentials) {
        guard let data = try? JSONEncoder().encode(c) else { return }
        let query: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = "EFStatus — EcoFlow API credentials"
        // Replace instead of update: macOS lets the build that created the item read it without
        // asking, while updating an item made by another version prompts (and fails if denied).
        SecItemDelete(query as CFDictionary)
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard status == errSecSuccess else {
            credLog.error("Keychain save failed: \(status, privacy: .public)")
            return
        }
        UserDefaults.standard.set(currentBuild, forKey: ownerKey)
        legacyKeys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    static func load() -> Credentials? {
        let query: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String:  true,
            kSecMatchLimit as String:  kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
           let data = out as? Data,
           let c = try? JSONDecoder().decode(Credentials.self, from: data) {
            // First read after an update: take the item over, so this version isn't asked again.
            if UserDefaults.standard.string(forKey: ownerKey) != currentBuild { save(c) }
            return c
        }
        return migrateLegacy()
    }

    private static func migrateLegacy() -> Credentials? {
        let d = UserDefaults.standard
        guard
            let ak = d.string(forKey: "accessKey"), !ak.isEmpty,
            let sk = d.string(forKey: "secretKey"), !sk.isEmpty,
            let sn = d.string(forKey: "serial"),    !sn.isEmpty
        else { return nil }
        let c = Credentials(accessKey: ak, secretKey: sk, serial: sn)
        save(c)
        return c
    }
}
