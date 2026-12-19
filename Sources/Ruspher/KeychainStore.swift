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
