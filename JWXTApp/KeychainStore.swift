import Foundation
import Security

/// 简单的 Keychain 封装，只用来保存登录密码。
///
/// 安全约定（重要）：
/// - 密码只存放在本机 Keychain 中，不写入 UserDefaults、不落盘到普通文件；
/// - 密码只会发送给学校教务系统域名（见 JWXTConfig.baseURL），不发送到任何第三方服务器。
enum KeychainStore {
    private static let service = "com.example.JWXTApp.credentials"

    /// 保存密码（account 一般传学号）。已存在则覆盖。
    @discardableResult
    static func save(password: String, account: String) -> Bool {
        delete(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(password.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    /// 读取已保存的密码，没有则返回 nil。
    static func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// 删除已保存的密码（退出登录时调用）。
    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
