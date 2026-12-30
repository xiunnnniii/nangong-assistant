import SwiftUI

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

/// 全 App 共用的彩色渐变背景，让液态玻璃卡片/底栏有可折射的内容。
struct AppBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                Color.blue.opacity(0.35),
                Color.purple.opacity(0.25),
                Color.orange.opacity(0.20)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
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
