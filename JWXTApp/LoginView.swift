import SwiftUI

/// 登录页：学号 + 密码（+ 可选验证码）。
///
/// 安全约定：密码只存本机 Keychain、只发往学校教务域名（见 KeychainStore / JWXTClient）。
/// TODO: 登录页初次打开通常没有验证码；若本校多次失败后要求验证码，
/// 需要在这里加载验证码图片（正方常见路径 /kaptcha，待抓包核实）并刷新。
struct LoginView: View {
    @Environment(AuthState.self) private var authState

    @State private var username = ""
    @State private var password = ""
    @State private var captcha = ""
    @State private var showCaptchaField = false
    @State private var rememberPassword = true

    var body: some View {
        ZStack {
            AppBackground()

            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 8) {
                        Image(systemName: "graduationcap.fill")
                            .font(.system(size: 52))
                        Text("南工助手")
                            .font(.largeTitle.bold())
                        Text("南昌工学院教务系统")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 48)

                    // 液态玻璃登录卡片
                    VStack(spacing: 16) {
                        TextField("学号", text: $username)
                            .textContentType(.username)
                            .keyboardType(.asciiCapable)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .padding()
                            .background(Color.secondary.opacity(0.12), in: .rect(cornerRadius: 16))

                        SecureField("密码", text: $password)
                            .textContentType(.password)
                            .padding()
                            .background(Color.secondary.opacity(0.12), in: .rect(cornerRadius: 16))

                        if showCaptchaField {
                            TextField("验证码", text: $captcha)
                                .keyboardType(.asciiCapable)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .padding()
                                .background(Color.secondary.opacity(0.12), in: .rect(cornerRadius: 16))
                        }

                        Toggle("记住密码（存本机 Keychain）", isOn: $rememberPassword)
                            .font(.subheadline)

                        if let errorMessage = authState.errorMessage {
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }

                        Button {
                            Task {
                                await authState.login(
                                    username: username.trimmingCharacters(in: .whitespaces),
                                    password: password,
                                    captcha: showCaptchaField ? captcha : nil,
                                    rememberPassword: rememberPassword
                                )
                                // 服务器要求验证码时展开验证码输入框
                                if authState.errorMessage?.contains("验证码") == true {
                                    showCaptchaField = true
                                }
                            }
                        } label: {
                            if authState.isLoggingIn {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                            } else {
                                Text("登录")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        .disabled(username.isEmpty || password.isEmpty || authState.isLoggingIn)

                        Button(showCaptchaField ? "隐藏验证码输入" : "需要输入验证码？") {
                            showCaptchaField.toggle()
                        }
                        .buttonStyle(.glass)
                        .font(.subheadline)
                    }
                    .padding(20)
                    .glassEffect(.regular, in: .rect(cornerRadius: 28))

                    Text("密码只保存在本机 Keychain，只会发送给学校教务系统。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
        }
        .onAppear {
            // 预填已保存的学号
            if username.isEmpty {
                username = authState.username
            }
        }
    }
}
