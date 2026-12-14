import Foundation
import Security

enum KeychainStore {
    private static let service = "com.obscam.srt4k.mac"
    private static let obsAccount = "obs_websocket_password"
    private static let cloudApiKeyAccount = "cloud_signaling_api_key"

    @discardableResult
    static func saveObsPassword(_ password: String) -> Bool {
        saveSecret(password, account: obsAccount)
    }

    static func loadObsPassword() -> String {
        loadSecret(account: obsAccount)
    }

    @discardableResult
    static func deleteObsPassword() -> Bool {
        deleteSecret(account: obsAccount)
    }

    @discardableResult
    static func saveCloudApiKey(_ key: String) -> Bool {
        saveSecret(key, account: cloudApiKeyAccount)
    }

    static func loadCloudApiKey() -> String {
        loadSecret(account: cloudApiKeyAccount)
    }

    @discardableResult
    static func deleteCloudApiKey() -> Bool {
        deleteSecret(account: cloudApiKeyAccount)
    }

    @discardableResult
    private static func saveSecret(_ secret: String, account: String) -> Bool {
        if secret.isEmpty {
            return deleteSecret(account: account)
        }
        guard let data = secret.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecSuccess {
            return SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess
        }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private static func loadSecret(account: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let text = String(data: data, encoding: .utf8) else {
            return ""
        }
        return text
    }

    @discardableResult
    private static func deleteSecret(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
