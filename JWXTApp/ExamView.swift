import SwiftUI

/// 考试页：考试安排列表（课程、时间、考场、座位号），可切换学年学期，下拉刷新。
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
                LazyVStack(spacing: 14) {
                    ForEach(exams) { exam in
                        examCard(exam)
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
            HStack {
                Text(exam.courseName.isEmpty ? "未命名课程" : exam.courseName)
                    .font(.headline)
                Spacer()
                if !exam.examName.isEmpty {
                    Text(exam.examName)
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .glassEffect(.regular, in: .capsule)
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
