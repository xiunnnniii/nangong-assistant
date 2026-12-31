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
    @State private var pendingImage: UIImage?
    @State private var showCropEditor = false
    @State private var photoError: String?
    @State private var globalTimes: [String: SectionTime] = [:]

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(spacing: 20) {
                        profileCard

                        sectionTimeSettingsCard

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
        .onAppear {
            globalTimes = SectionTimes.loadGlobal()
        }
    }



    /// 节次时间设置：每组节次的开始/结束时间，课表显示、日历导入共用。
    private var sectionTimeSettingsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("节次时间设置")
                .font(.headline)
            ForEach(SectionTimes.groups, id: \.start) { group in
                HStack {
                    Text(group.label)
                        .font(.subheadline)
                    Spacer()
                    DatePicker("开始", selection: minuteBinding(forGroup: group, isStart: true),
                               displayedComponents: .hourAndMinute)
                        .labelsHidden()
                    Text("—").foregroundStyle(.secondary)
                    DatePicker("结束", selection: minuteBinding(forGroup: group, isStart: false),
                               displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
            }
            Text("课表卡片会显示每节课的时间和上课/下课倒计时；写入日历时也用这里的时间，单门课的独立时间在导入页设置。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private func minuteBinding(
        forGroup group: (start: Int, label: String, fallback: SectionTime),
        isStart: Bool
    ) -> Binding<Date> {
        Binding(
            get: {
                let time = globalTimes[String(group.start)] ?? group.fallback
                let minute = isStart ? time.startMinute : time.endMinute
                return Calendar.current.date(
                    bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()
                ) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                var time = globalTimes[String(group.start)] ?? group.fallback
                if isStart {
                    time.startMinute = minute
                } else {
                    time.endMinute = minute
                }
                globalTimes[String(group.start)] = time
                SectionTimes.saveGlobal(globalTimes)
            }
        )
    }

    /// 背景设置：选照片做自定义背景，调遮罩强度保可读性，或恢复默认背景。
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
                    // 先把照片读出来进裁剪编辑，确认后再应用为背景。
                    // 有些照片（大图/HEIC）直接读 Data 可能失败，
                    // 失败时给出提示而不是毫无反应。
                    photoError = nil
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        pendingImage = image
                        showCropEditor = true
                    } else {
                        photoError = "这张照片读取失败，换一张试试"
                    }
                    photoItem = nil
                }
            }
            .sheet(isPresented: $showCropEditor) {
                if let pendingImage {
                    BackgroundCropView(image: pendingImage) { cropped in
                        backgroundStore.setImage(cropped)
                        showCropEditor = false
                    } onCancel: {
                        showCropEditor = false
                    }
                }
            }

            if let photoError {
                Text(photoError)
                    .font(.caption)
                    .foregroundStyle(.red)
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
                    Text("恢复默认背景背景")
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


/// 背景图裁剪编辑：拖动选保留区域、双指缩放，确认后按屏幕比例裁剪应用。
/// 预览框就是屏幕比例，所见即所得；渲染时用 ImageRenderer 截取预览内容。
struct BackgroundCropView: View {
    let image: UIImage
    var onApply: (UIImage) -> Void
    var onCancel: () -> Void

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var previewFrameSize: CGSize = .zero

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("拖动图片选择保留区域，双指缩放")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                GeometryReader { geometry in
                    let frameSize = cropFrameSize(in: geometry.size)
                    ZStack {
                        Color.black.opacity(0.85)
                        cropPreview(frameSize: frameSize)
                            .frame(width: frameSize.width, height: frameSize.height)
                            .clipped()
                            .onAppear { previewFrameSize = frameSize }
                            .onChange(of: frameSize) { _, newSize in
                                previewFrameSize = newSize
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(Color.white.opacity(0.9), lineWidth: 2)
                            )
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .gesture(dragGesture)
                    .gesture(magnificationGesture)
                }
                .padding(.horizontal)

                HStack(spacing: 16) {
                    Button("取消", role: .cancel) { onCancel() }
                        .buttonStyle(.glass)
                        .controlSize(.large)
                    Button("应用为背景") { applyCrop() }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                }
                .padding(.bottom)
            }
            .navigationTitle("裁剪背景图")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// 裁剪框尺寸：按屏幕宽高比，在可用区域内尽量大。
    private func cropFrameSize(in available: CGSize) -> CGSize {
        let screen = UIScreen.main.bounds.size
        let aspect = screen.width / screen.height
        let width = min(available.width, available.height * aspect)
        return CGSize(width: width, height: width / aspect)
    }

    private func cropPreview(frameSize: CGSize) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: frameSize.width, height: frameSize.height)
            .scaleEffect(scale)
            .offset(offset)
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                offset = CGSize(width: lastOffset.width + value.translation.width,
                                height: lastOffset.height + value.translation.height)
            }
            .onEnded { _ in lastOffset = offset }
    }

    private var magnificationGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(max(lastScale * value.magnification, 1), 5)
            }
            .onEnded { _ in lastScale = scale }
    }

    /// 按当前预览的缩放/位移渲染裁剪结果（输出宽度约 1170，够做背景）。
    @MainActor
    private func applyCrop() {
        let screen = UIScreen.main.bounds.size
        let outputWidth: CGFloat = 1170
        let frameSize = CGSize(width: outputWidth,
                               height: outputWidth * screen.height / screen.width)
        // 预览框与输出的比例换算位移
        let previewWidth = previewFrameSize.width > 0
            ? previewFrameSize.width : UIScreen.main.bounds.width - 32
        let ratio = frameSize.width / previewWidth
        let renderer = ImageRenderer(content:
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: frameSize.width, height: frameSize.height)
                .scaleEffect(scale)
                .offset(x: offset.width * ratio, y: offset.height * ratio)
                .frame(width: frameSize.width, height: frameSize.height)
                .clipped()
        )
        renderer.scale = 1
        if let cropped = renderer.uiImage {
            onApply(cropped)
        } else {
            onCancel()
        }
    }
}
