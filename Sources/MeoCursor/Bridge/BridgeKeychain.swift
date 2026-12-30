import Foundation
import Security

/// Persists Bridge secrets on disk under Application Support.
///
/// Historically used the macOS Keychain; ad-hoc / re-signed builds then prompt for
/// the login password on every install. A 0600 file under MeoCursor’s support
/// directory avoids that ACL prompt while keeping the same call sites.
enum BridgeKeychain {
    private static let keychainService = "com.meetrice.meocursor.bridge"
    private static let fileName = "bridge-secrets.json"

    private static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("MeoCursor", isDirectory: true)
    }

    private static var secretsURL: URL {
        supportDirectory.appendingPathComponent(fileName)
    }

    static func save(account: String, secret: String) {
        var map = readFileMap()
        map[account] = secret
        writeFileMap(map)
        // Drop legacy Keychain copy so rebuilt apps stop asking for the login password.
        deleteKeychain(account: account)
    }

    static func load(account: String) -> String? {
        if let fromFile = readFileMap()[account], !fromFile.isEmpty {
            return fromFile
        }
        // One-shot migration from older Keychain installs.
        guard let legacy = loadKeychain(account: account), !legacy.isEmpty else { return nil }
        save(account: account, secret: legacy)
        return legacy
    }

    static func delete(account: String) {
        var map = readFileMap()
        map.removeValue(forKey: account)
        if map.isEmpty {
            try? FileManager.default.removeItem(at: secretsURL)
        } else {
            writeFileMap(map)
        }
        deleteKeychain(account: account)
    }

    // MARK: - File

    private static func ensureSupportDirectory() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: supportDirectory.path) {
            try? fm.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        }
    }

    private static func readFileMap() -> [String: String] {
        guard let data = try? Data(contentsOf: secretsURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String]
        else { return [:] }
        return obj
    }

    private static func writeFileMap(_ map: [String: String]) {
        ensureSupportDirectory()
        guard let data = try? JSONSerialization.data(withJSONObject: map, options: [.prettyPrinted, .sortedKeys]) else {
            return
        }
        do {
            try data.write(to: secretsURL, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: secretsURL.path
            )
        } catch {
            NSLog("[MeoCursor] bridge secrets write failed: %@", error.localizedDescription)
        }
    }

    // MARK: - Legacy Keychain (read / delete only)

    private static func loadKeychain(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        guard status == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func deleteKeychain(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
