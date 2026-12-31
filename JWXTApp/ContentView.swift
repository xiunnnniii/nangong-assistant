import SwiftUI
import UIKit

/// 根视图：未登录显示登录页，已登录显示四个页签的悬浮底栏。
/// 部署目标 iOS 26.0，液态玻璃（Liquid Glass）为系统原生效果，在 iOS 27 上同样原生呈现。
struct ContentView: View {
    @Environment(AuthState.self) private var authState

    var body: some View {
        Group {
            if authState.isLoggedIn {
                mainTabs
            } else {
                LoginView()
            }
        }
        .task {
            await authState.attemptAutoLogin()
        }
    }

    private var mainTabs: some View {
        TabView {
            Tab("课表", systemImage: "calendar") {
                ScheduleView()
            }
            Tab("考试", systemImage: "pencil.and.list.clipboard") {
                ExamView()
            }
            Tab("消息", systemImage: "bell") {
                MessagesView()
            }
            Tab("我的", systemImage: "person.crop.circle") {
                ProfileView()
            }
        }
        // 向下滚动时底栏自动收起（iOS 26+ 悬浮底栏行为）
        .tabBarMinimizeBehavior(.onScrollDown)
    }
}

/// 自定义背景设置（在「我的」页里改）：用户选的照片存本机 Documents，
/// 遮罩强度和是否启用存 UserDefaults。背景图会先轻微模糊再盖一层
/// 系统背景色遮罩，保证玻璃卡片上的文字可读。
@Observable
final class BackgroundStore {
    static let shared = BackgroundStore()

    private(set) var image: UIImage?
    var useCustom: Bool {
        didSet { UserDefaults.standard.set(useCustom, forKey: "background.useCustom") }
    }
    /// 遮罩强度 0...0.8，越大背景越淡、文字越清楚。
    var maskOpacity: Double {
        didSet { UserDefaults.standard.set(maskOpacity, forKey: "background.maskOpacity") }
    }

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("custom-background.jpg")
    }

    private init() {
        useCustom = UserDefaults.standard.bool(forKey: "background.useCustom")
        let savedMask = UserDefaults.standard.double(forKey: "background.maskOpacity")
        maskOpacity = savedMask == 0 ? 0.35 : savedMask
        if let data = try? Data(contentsOf: fileURL) {
            image = UIImage(data: data)
        }
    }

    /// 保存裁剪好的背景图。
    func setImage(_ cropped: UIImage) {
        if let jpeg = cropped.jpegData(compressionQuality: 0.85) {
            try? jpeg.write(to: fileURL)
        }
        image = cropped
        useCustom = true
    }

    /// 保存用户选的照片：等比缩到最长边 1600 再存 JPEG，避免原图占空间和卡顿。
    func setImage(data: Data) {
        guard let original = UIImage(data: data) else { return }
        let maxSide: CGFloat = 1600
        let scale = min(1, maxSide / max(original.size.width, original.size.height))
        let size = CGSize(width: original.size.width * scale,
                          height: original.size.height * scale)
        let resized = UIGraphicsImageRenderer(size: size).image { _ in
            original.draw(in: CGRect(origin: .zero, size: size))
        }
        if let jpeg = resized.jpegData(compressionQuality: 0.85) {
            try? jpeg.write(to: fileURL)
        }
        image = resized
        useCustom = true
    }

    /// 恢复默认渐变背景，并删除已保存的照片。
    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
        image = nil
        useCustom = false
    }
}

/// 全 App 共用背景：默认彩色渐变（让液态玻璃有可折射的内容）；
/// 用户在「我的」里设了自定义照片时，显示照片 + 模糊 + 遮罩保可读性。
struct AppBackground: View {
    @State private var store = BackgroundStore.shared

    var body: some View {
        // 用 GeometryReader 把背景严格限制在屏幕尺寸内并裁剪，
        // 否则大图 scaledToFill 会撑大布局、把所有 UI 拉伸变形。
        GeometryReader { geometry in
            ZStack {
                Color(.systemBackground)
                if store.useCustom, let image = store.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .blur(radius: 6)
                    // 遮罩：系统背景色按强度覆盖，深色/浅色模式自动适配
                    Color(.systemBackground)
                        .opacity(store.maskOpacity)
                } else {
                LinearGradient(
                    colors: [
                        Color.blue.opacity(0.35),
                        Color.purple.opacity(0.25),
                        Color.orange.opacity(0.20)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                    )
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .ignoresSafeArea()
    }
}

/// 加载中状态。
struct LoadingStateView: View {
    var text: String = "加载中…"

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(text)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 错误状态，带重试按钮（玻璃按钮）。
struct ErrorStateView: View {
    var message: String
    var retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("加载失败", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("重试", action: retry)
                .buttonStyle(.glassProminent)
        }
    }
}
