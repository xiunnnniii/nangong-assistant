import SwiftUI

/// 考试页：考试安排列表（课程、倒计时、时间、考场、座位号），可切换学年学期，下拉刷新。
/// 排序：还没考的按日期从近到远排在前面（最近的优先），已结束的排在后面。
struct ExamView: View {
    @Environment(AuthState.self) private var authState

    @State private var term = AcademicTerm.current()
    @State private var exams: [ExamItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                content
            }
            .navigationTitle("考试")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    TermPickerView(term: $term)
                }
            }
        }
        .task(id: term) {
            await load()
        }
    }

    /// 即将到来的考试：日期从近到远；解析不到日期的排在这一组最后。
    private var upcomingExams: [ExamItem] {
        exams.filter { !$0.isFinished }.sorted {
            ($0.examDate ?? .distantFuture) < ($1.examDate ?? .distantFuture)
        }
    }

    /// 已经结束的考试：最近结束的排前面。
    private var finishedExams: [ExamItem] {
        exams.filter { $0.isFinished }.sorted {
            ($0.examDate ?? .distantPast) > ($1.examDate ?? .distantPast)
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && exams.isEmpty {
            LoadingStateView(text: "正在加载考试安排…")
        } else if let errorMessage, exams.isEmpty {
            ErrorStateView(message: errorMessage) {
                Task { await load() }
            }
        } else if exams.isEmpty {
            ContentUnavailableView(
                "暂无考试安排",
                systemImage: "pencil.and.list.clipboard",
                description: Text("\(term.displayName) 没有查到考试安排")
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if !upcomingExams.isEmpty {
                        Text("即将考试")
                            .font(.headline)
                        ForEach(upcomingExams) { exam in
                            examCard(exam)
                        }
                    }
                    if !finishedExams.isEmpty {
                        Text("已结束")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                            .padding(.top, upcomingExams.isEmpty ? 0 : 10)
                        ForEach(finishedExams) { exam in
                            examCard(exam)
                                .opacity(0.55)
                        }
                    }
                }
                .padding()
                .padding(.bottom, 60)
            }
            .refreshable {
                await load()
            }
        }
    }

    private func examCard(_ exam: ExamItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(exam.courseName.isEmpty ? "未命名课程" : exam.courseName)
                        .font(.headline)
                    if !exam.examName.isEmpty {
                        // 考试类型标签：卡片本身已是玻璃，标签用半透明色块，
                        // 不要再叠 glassEffect，避免玻璃叠玻璃。
                        Text(exam.examName)
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.15), in: .capsule)
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Spacer()
                if let countdown = exam.countdownText {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(countdown)
                            .font(.headline)
                            .foregroundStyle(countdownColor(exam))
                        if let date = exam.examDate {
                            Text(date, format: .dateTime.month().day().weekday(.abbreviated))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !exam.time.isEmpty {
                Label(exam.time, systemImage: "clock")
                    .font(.subheadline)
            }
            HStack(spacing: 16) {
                if !exam.room.isEmpty {
                    Label(exam.room, systemImage: "mappin.and.ellipse")
                }
                if !exam.seat.isEmpty {
                    Label("座位 \(exam.seat)", systemImage: "chair")
                }
                if !exam.campus.isEmpty {
                    Label(exam.campus, systemImage: "building.2")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    /// 倒计时颜色：3 天内红色提醒，7 天内橙色，其余默认色；已结束灰色。
    private func countdownColor(_ exam: ExamItem) -> Color {
        guard let days = exam.daysUntilExam else { return .primary }
        switch days {
        case ..<0: return .secondary
        case 0...3: return .red
        case 4...7: return .orange
        default: return .primary
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            exams = try await JWXTClient.shared.fetchExams(term: term)
        } catch let error as JWXTError where error == .sessionExpired {
            authState.handleSessionExpired()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
