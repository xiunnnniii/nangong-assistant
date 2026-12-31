import SwiftUI

/// 消息页：两个分段——消息（消息概览）/ 通知（新闻列表），分别加载。
/// 两个入口均已登录核实（2026-12-31）：/xtgl/index_cxDbsy.html?flag=1 与
/// /xtgl/xwck_cxMoreXwList.html；JSON 结构未抓包验证，网络层做 JSON/HTML 双解析兜底，
/// 解析不到数据时显示空状态，不展示编造的内容。
struct MessagesView: View {
    @Environment(AuthState.self) private var authState

    private enum Segment: String, CaseIterable {
        case messages = "消息"
        case notices = "通知"
    }

    @State private var segment: Segment = .messages

    @State private var messages: [MessageItem] = []
    @State private var messagesLoaded = false
    @State private var messagesError: String?

    @State private var notices: [NoticeItem] = []
    @State private var noticesLoaded = false
    @State private var noticesError: String?

    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                VStack(spacing: 0) {
                    Picker("分类", selection: $segment) {
                        ForEach(Segment.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.top, 8)

                    content
                }
            }
            .navigationTitle("消息")
        }
        .task(id: segment) {
            await loadIfNeeded()
        }
    }

    /// 消息按创建时间从新到旧排列（解析不到日期的排最后）。
    private var sortedMessages: [MessageItem] {
        messages.sorted {
            (parseJWXTDate($0.date) ?? .distantPast) > (parseJWXTDate($1.date) ?? .distantPast)
        }
    }

    /// 通知按发布时间从新到旧排列（解析不到日期的排最后）。
    private var sortedNotices: [NoticeItem] {
        notices.sorted {
            (parseJWXTDate($0.date) ?? .distantPast) > (parseJWXTDate($1.date) ?? .distantPast)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch segment {
        case .messages:
            if isLoading && messages.isEmpty {
                LoadingStateView(text: "正在加载消息…")
            } else if let messagesError, messages.isEmpty {
                ErrorStateView(message: messagesError) {
                    Task { await loadMessages() }
                }
            } else if messagesLoaded && messages.isEmpty {
                emptyState(
                    title: "暂无消息",
                    systemImage: "bell.slash",
                    description: "教务系统暂时没有新的消息"
                ) {
                    Task { await loadMessages() }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(sortedMessages) { message in
                            messageCard(message)
                        }
                    }
                    .padding()
                    .padding(.bottom, 60)
                }
                .refreshable {
                    await loadMessages()
                }
            }
        case .notices:
            if isLoading && notices.isEmpty {
                LoadingStateView(text: "正在加载通知…")
            } else if let noticesError, notices.isEmpty {
                ErrorStateView(message: noticesError) {
                    Task { await loadNotices() }
                }
            } else if noticesLoaded && notices.isEmpty {
                emptyState(
                    title: "暂无通知",
                    systemImage: "newspaper",
                    description: "教务系统暂时没有新的通知"
                ) {
                    Task { await loadNotices() }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(sortedNotices) { notice in
                            noticeCard(notice)
                        }
                    }
                    .padding()
                    .padding(.bottom, 60)
                }
                .refreshable {
                    await loadNotices()
                }
            }
        }
    }

    private func emptyState(
        title: String,
        systemImage: String,
        description: String,
        refresh: @escaping () -> Void
    ) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(description)
        } actions: {
            Button("刷新", action: refresh)
                .buttonStyle(.glass)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func messageCard(_ message: MessageItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(message.title)
                .font(.headline)
            if !message.summary.isEmpty {
                Text(message.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            HStack(spacing: 12) {
                if !message.role.isEmpty {
                    Label(message.role, systemImage: "person.2")
                }
                if !message.date.isEmpty {
                    Label(message.date, systemImage: "clock")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private func noticeCard(_ notice: NoticeItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(notice.title)
                .font(.headline)
            HStack(spacing: 12) {
                if !notice.publisher.isEmpty {
                    Label(notice.publisher, systemImage: "person")
                }
                if !notice.date.isEmpty {
                    Label(notice.date, systemImage: "clock")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    /// 切到某个分段时若还没加载过才加载，已加载的保留，下拉可刷新。
    private func loadIfNeeded() async {
        switch segment {
        case .messages where !messagesLoaded:
            await loadMessages()
        case .notices where !noticesLoaded:
            await loadNotices()
        default:
            break
        }
    }

    private func loadMessages() async {
        isLoading = true
        messagesError = nil
        defer { isLoading = false }
        do {
            let result = try await JWXTClient.shared.fetchMessages()
            messages = result.items
            messagesLoaded = true
        } catch let error as JWXTError where error == .sessionExpired {
            authState.handleSessionExpired()
        } catch {
            messagesError = error.localizedDescription
        }
    }

    private func loadNotices() async {
        isLoading = true
        noticesError = nil
        defer { isLoading = false }
        do {
            let result = try await JWXTClient.shared.fetchNotices()
            notices = result.items
            noticesLoaded = true
        } catch let error as JWXTError where error == .sessionExpired {
            authState.handleSessionExpired()
        } catch {
            noticesError = error.localizedDescription
        }
    }
}
