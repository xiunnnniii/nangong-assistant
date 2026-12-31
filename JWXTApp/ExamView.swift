import SwiftUI

/// 考试页：两个分段——考试安排 / 成绩查询，可切换学年学期，下拉刷新。
/// 考试安排排序：还没考的按日期从近到远排在前面（最近的优先），已结束的排在后面。
/// 成绩查询（gnmkdm=N305005）：课程成绩、学分、绩点，顶部汇总平均绩点与总学分。
struct ExamView: View {
    @Environment(AuthState.self) private var authState

    private enum Segment: String, CaseIterable {
        case exams = "考试安排"
        case grades = "成绩查询"
    }

    @State private var segment: Segment = .exams
    @State private var term = AcademicTerm.current()
    @State private var exams: [ExamItem] = []
    @State private var grades: [GradeItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var selectedGrade: GradeItem?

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
            .navigationTitle("考试")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    TermPickerView(term: $term)
                }
            }
        }
        .task(id: "\(segment.rawValue)-\(term.year)-\(term.term)") {
            await load()
        }
        .sheet(item: $selectedGrade) { grade in
            GradeDetailView(grade: grade, term: term)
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
        switch segment {
        case .exams:
            examsContent
        case .grades:
            gradesContent
        }
    }

    @ViewBuilder
    private var examsContent: some View {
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


    @ViewBuilder
    private var gradesContent: some View {
        if isLoading && grades.isEmpty {
            LoadingStateView(text: "正在加载成绩…")
        } else if let errorMessage, grades.isEmpty {
            ErrorStateView(message: errorMessage) {
                Task { await load() }
            }
        } else if grades.isEmpty {
            ContentUnavailableView(
                "暂无成绩",
                systemImage: "chart.bar.doc.horizontal",
                description: Text("\(term.displayName) 没有查到成绩记录")
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 14) {
                    gradeSummaryCard
                    ForEach(grades) { grade in
                        Button {
                            selectedGrade = grade
                        } label: {
                            gradeCard(grade)
                        }
                        .buttonStyle(.plain)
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

    /// 成绩汇总：按学分加权的平均绩点、总学分、课程数。
    private var gradeSummaryCard: some View {
        HStack(spacing: 0) {
            summaryItem(title: "平均绩点", value: averageGradePointText)
            summaryItem(title: "总学分", value: totalCreditText)
            summaryItem(title: "课程数", value: "\(grades.count)")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private func summaryItem(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title3.bold())
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var averageGradePointText: String {
        var weightedSum = 0.0
        var creditSum = 0.0
        for grade in grades {
            if let point = grade.gradePointValue, grade.creditValue > 0 {
                weightedSum += point * grade.creditValue
                creditSum += grade.creditValue
            }
        }
        guard creditSum > 0 else { return "—" }
        return String(format: "%.2f", weightedSum / creditSum)
    }

    private var totalCreditText: String {
        let total = grades.reduce(0) { $0 + $1.creditValue }
        return total.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(total)) : String(format: "%.1f", total)
    }

    private func gradeCard(_ grade: GradeItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(grade.courseName.isEmpty ? "未命名课程" : grade.courseName)
                    .font(.headline)
                HStack(spacing: 12) {
                    if !grade.credit.isEmpty {
                        Text("学分 \(grade.credit)")
                    }
                    if !grade.gradePoint.isEmpty {
                        Text("绩点 \(grade.gradePoint)")
                    }
                    if !grade.nature.isEmpty {
                        Text(grade.nature)
                    }
                    if !grade.examNature.isEmpty, grade.examNature != "正常考试" {
                        Text(grade.examNature)
                            .foregroundStyle(.orange)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                if !grade.teacher.isEmpty || !grade.category.isEmpty {
                    Text([grade.teacher, grade.category]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(grade.grade.isEmpty ? "—" : grade.grade)
                    .font(.title2.bold())
                    .foregroundStyle(grade.isFailed ? Color.red : Color.accentColor)
                Text("分项详情 ›")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private func examCard(_ exam: ExamItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(exam.courseName.isEmpty ? "未命名课程" : exam.courseName)
                        .font(.headline)
                    if !exam.examName.isEmpty {
                        // 考试类型：不用背景，只用强调色文字。
                        Text(exam.examName)
                            .font(.caption.bold())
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
            switch segment {
            case .exams:
                exams = try await JWXTClient.shared.fetchExams(term: term)
            case .grades:
                grades = try await JWXTClient.shared.fetchGrades(term: term)
            }
        } catch let error as JWXTError where error == .sessionExpired {
            authState.handleSessionExpired()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}


/// 成绩分项详情页：平时分 / 考试分等构成（分项、占比、得分）。
struct GradeDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthState.self) private var authState

    let grade: GradeItem
    let term: AcademicTerm

    @State private var items: [GradeDetailItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        summaryCard
                        detailCard
                    }
                    .padding()
                }
            }
            .navigationTitle("成绩详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .task {
            await load()
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(grade.courseName.isEmpty ? "未命名课程" : grade.courseName)
                    .font(.headline)
                Spacer()
                Text(grade.grade.isEmpty ? "—" : grade.grade)
                    .font(.title2.bold())
                    .foregroundStyle(grade.isFailed ? Color.red : Color.accentColor)
            }
            HStack(spacing: 12) {
                if !grade.credit.isEmpty { Text("学分 \(grade.credit)") }
                if !grade.gradePoint.isEmpty { Text("绩点 \(grade.gradePoint)") }
                if !grade.teacher.isEmpty { Text(grade.teacher) }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    @ViewBuilder
    private var detailCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("成绩构成")
                .font(.headline)
            if isLoading {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在加载分项…")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
            } else if let errorMessage {
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if items.isEmpty {
                Text("暂无分项记录，可能是教师尚未录入平时分/考试分构成。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items) { item in
                    HStack {
                        Text(item.name)
                        if !item.ratio.isEmpty {
                            Text("占比 \(item.ratio)%")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(item.score)
                            .font(.headline)
                            .foregroundStyle(Color.accentColor)
                    }
                    .font(.subheadline)
                    if item.id != items.last?.id {
                        Divider()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private func load() async {
        guard !grade.teachingClassID.isEmpty else {
            errorMessage = "这条成绩没有教学班信息，无法查询分项。"
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            items = try await JWXTClient.shared.fetchGradeDetail(
                term: term, teachingClassID: grade.teachingClassID
            )
        } catch let error as JWXTError where error == .sessionExpired {
            dismiss()
            authState.handleSessionExpired()
        } catch {
            errorMessage = "分项加载失败：\(error.localizedDescription)"
        }
    }
}
