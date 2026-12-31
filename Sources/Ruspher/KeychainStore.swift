import Foundation
import Security

protocol SecretStoring {
    func get(account: String) -> String?
    @discardableResult
    func set(_ value: String, account: String) -> Bool
    @discardableResult
    func delete(account: String) -> Bool
}

/// Minimal wrapper around macOS Keychain for generic password items.
/// Uses the standard login keychain so ad-hoc signed builds work without
/// data-protection keychain entitlements.
struct KeychainStore: SecretStoring {
    static let shared = KeychainStore(service: "dev.ruspher.Ruspher")

    let service: String

    init(service: String) {
        self.service = service
    }

    func get(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func set(_ value: String, account: String) -> Bool {
        if value.isEmpty {
            return delete(account: account)
        }

        guard let data = value.data(using: .utf8) else { return false }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus != errSecItemNotFound {
            Log.write("keychain update failed account=\(account) status=\(updateStatus)")
            return false
        }

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus != errSecSuccess {
            Log.write("keychain add failed account=\(account) status=\(addStatus)")
            return false
        }
        return true
    }

    @discardableResult
    func delete(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return true
        }
        Log.write("keychain delete failed account=\(account) status=\(status)")
        return false
    }
}

/// Stores secrets in a private (0600) JSON file inside Application Support.
/// The login Keychain prompts for the user's password whenever a locally signed
/// build is recompiled and its cdhash changes; a private file avoids that
/// prompt completely while keeping the key out of UserDefaults/plists.
struct FileSecretStore: SecretStoring {
    static let shared = FileSecretStore()

    private let lock = NSLock()
    private let directory: URL
    private let fileURL: URL

    init(directory: URL? = nil) {
        let base: URL
        if let directory {
            base = directory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            base = appSupport.appendingPathComponent("Ruspher", isDirectory: true)
        }
        self.directory = base
        self.fileURL = base.appendingPathComponent("secrets.json")
    }

    func get(account: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return loadUnlocked()[account]
    }

    @discardableResult
    func set(_ value: String, account: String) -> Bool {
        if value.isEmpty {
            return delete(account: account)
        }
        lock.lock()
        defer { lock.unlock() }
        var values = loadUnlocked()
        values[account] = value
        return persistUnlocked(values)
    }

    @discardableResult
    func delete(account: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var values = loadUnlocked()
        guard values.removeValue(forKey: account) != nil else { return true }
        return persistUnlocked(values)
    }

    private func loadUnlocked() -> [String: String] {
        guard let data = try? Data(contentsOf: fileURL),
              let values = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return values
    }

    private func persistUnlocked(_ values: [String: String]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

            if values.isEmpty {
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    try FileManager.default.removeItem(at: fileURL)
                }
                return true
            }

            let data = try JSONEncoder().encode(values)
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return true
        } catch {
            Log.write("secret file write failed: \(error.localizedDescription)")
            return false
        }
    }
}
