import Foundation
import Observation

/// 登录状态管理（@Observable）。
///
/// 安全约定：密码只存本机 Keychain（见 KeychainStore），只发往学校教务域名；
/// 学号只存 UserDefaults 用于登录页预填，不含任何敏感信息。
@MainActor
@Observable
final class AuthState {
    var isLoggedIn = false
    var username = ""
    var isLoggingIn = false
    var errorMessage: String?

    private let client = JWXTClient.shared
    private let usernameKey = "jwxt.savedUsername"

    init() {
        username = UserDefaults.standard.string(forKey: usernameKey) ?? ""
    }

    /// 是否有已保存的密码（可尝试自动登录）。
    var hasSavedPassword: Bool {
        !username.isEmpty && KeychainStore.load(account: username) != nil
    }

    func login(username: String, password: String, captcha: String?, rememberPassword: Bool) async {
        isLoggingIn = true
        errorMessage = nil
        defer { isLoggingIn = false }
        do {
            try await client.login(username: username, password: password, captcha: captcha)
            self.username = username
            UserDefaults.standard.set(username, forKey: usernameKey)
            if rememberPassword {
                KeychainStore.save(password: password, account: username)
            } else {
                KeychainStore.delete(account: username)
            }
            isLoggedIn = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// App 启动时若 Keychain 里有密码，尝试自动登录；失败则停留在登录页，不报错打扰。
    func attemptAutoLogin() async {
        guard !isLoggedIn, hasSavedPassword,
              let password = KeychainStore.load(account: username) else {
            return
        }
        isLoggingIn = true
        defer { isLoggingIn = false }
        do {
            try await client.login(username: username, password: password)
            isLoggedIn = true
        } catch {
            // 自动登录失败（密码变更、需验证码等）时静默回到登录页，由用户手动登录。
            isLoggedIn = false
        }
    }

    /// 接口返回登录页（会话过期）时调用：回到登录页并提示重新登录。
    func handleSessionExpired() {
        isLoggedIn = false
        errorMessage = "登录已过期，请重新登录"
    }

    /// 退出登录：清 Cookie、删 Keychain 里的密码、回登录页。
    func logout() {
        client.logout()
        if !username.isEmpty {
            KeychainStore.delete(account: username)
        }
        isLoggedIn = false
        errorMessage = nil
    }
}
