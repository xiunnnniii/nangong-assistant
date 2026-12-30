import SwiftUI

/// 我的页：个人信息卡片 + 退出登录。
/// 个人信息接口解析失败时显示学号和占位，不阻塞退出登录。
struct ProfileView: View {
    @Environment(AuthState.self) private var authState

    @State private var profile: StudentProfile?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(spacing: 20) {
                        profileCard

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }

                        Button(role: .destructive) {
                            authState.logout()
                        } label: {
                            Text("退出登录")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                    }
                    .padding()
                    .padding(.bottom, 60)
                }
                .refreshable {
                    await load()
                }
            }
            .navigationTitle("我的")
        }
        .task {
            await load()
        }
    }

    private var profileCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.secondary)

            if isLoading && profile == nil {
                ProgressView()
            } else {
                Text(displayName)
                    .font(.title2.bold())
                Text(displayStudentID)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(spacing: 10) {
                infoRow(title: "班级", value: profile?.className)
                infoRow(title: "专业", value: profile?.majorName)
                infoRow(title: "学院", value: profile?.collegeName)
                infoRow(title: "年级", value: profile?.grade)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }

    private var displayName: String {
        if let name = profile?.name, !name.isEmpty {
            return name
        }
        return "个人信息待加载"
    }

    private var displayStudentID: String {
        if let studentID = profile?.studentID, !studentID.isEmpty {
            return "学号 \(studentID)"
        }
        return authState.username.isEmpty ? "" : "学号 \(authState.username)"
    }

    private func infoRow(title: String, value: String?) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text((value?.isEmpty == false) ? value! : "—")
        }
        .font(.subheadline)
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            profile = try await JWXTClient.shared.fetchProfile()
        } catch let error as JWXTError where error == .sessionExpired {
            authState.handleSessionExpired()
        } catch {
            // 个人信息拉取失败不阻塞页面，显示学号占位并给出可读提示
            errorMessage = "个人信息加载失败：\(error.localizedDescription)"
        }
    }
}
