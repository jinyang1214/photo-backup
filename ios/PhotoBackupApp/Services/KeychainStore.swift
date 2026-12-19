import Foundation
import Security

/// Bearer Token 存 iOS Keychain（SPEC §4 鉴权锁定），不写 UserDefaults/明文文件。
enum KeychainStore {
    private static let service = "com.personal.photobackup.token"

    static func save(token: String, account: String = "default") throws {
        let data = Data(token.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let add = SecItemAdd(query.merging(attrs) { _, new in new } as CFDictionary, nil)
        if add == errSecDuplicateItem {
            let update = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
            guard update == errSecSuccess else {
                throw KeychainError.underlying(update)
            }
        } else if add != errSecSuccess {
            throw KeychainError.underlying(add)
        }
    }

    static func load(account: String = "default") -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String = "default") {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        _ = SecItemDelete(query as CFDictionary)
    }

    enum KeychainError: LocalizedError {
        case underlying(OSStatus)
        var errorDescription: String? {
            switch self {
            case .underlying(let s): return "钥匙串访问失败（状态 \(s)）"
            }
        }
    }
}
