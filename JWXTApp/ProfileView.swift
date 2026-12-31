import SwiftUI
import PhotosUI

/// 我的页：个人信息卡片 + 退出登录。
/// 个人信息接口解析失败时显示学号和占位，不阻塞退出登录。
struct ProfileView: View {
    @Environment(AuthState.self) private var authState

    @State private var profile: StudentProfile?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @Bindable private var backgroundStore = BackgroundStore.shared
    @State private var photoItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(spacing: 20) {
                        profileCard

                        backgroundSettingsCard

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


    /// 背景设置：选照片做自定义背景，调遮罩强度保可读性，或恢复默认渐变。
    private var backgroundSettingsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("背景设置")
                .font(.headline)

            PhotosPicker(selection: $photoItem, matching: .images) {
                Label(backgroundStore.image == nil ? "选择背景图" : "更换背景图",
                      systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .onChange(of: photoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        backgroundStore.setImage(data: data)
                    }
                    photoItem = nil
                }
            }

            if backgroundStore.image != nil {
                Toggle("使用自定义背景", isOn: $backgroundStore.useCustom)
                    .font(.subheadline)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("遮罩强度")
                        Spacer()
                        Text("\(Int(backgroundStore.maskOpacity * 100))%")
                            .foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                    Slider(value: $backgroundStore.maskOpacity, in: 0...0.8, step: 0.05)
                    Text("遮罩越强，背景越淡，文字越清楚；背景图还会轻微模糊。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button(role: .destructive) {
                    backgroundStore.clear()
                } label: {
                    Text("恢复默认渐变背景")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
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
