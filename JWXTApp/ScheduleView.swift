import SwiftUI

/// 学期选择器（课表和考试共用）：学年 + 学期，默认按当前日期推算。
/// 放在导航栏右上角，系统会给工具栏按钮自动加液态玻璃背景，
/// 这里不要再叠一层 glassEffect，否则会出现玻璃叠玻璃的异常。
/// 用单个 Menu 包住两个 Picker，展开后分别选学年和学期。
struct TermPickerView: View {
    @Binding var term: AcademicTerm

    var body: some View {
        Menu {
            Picker("学年", selection: $term.year) {
                ForEach(yearOptions, id: \.self) { year in
                    Text("\(year)-\(year + 1) 学年").tag(year)
                }
            }
            Picker("学期", selection: $term.term) {
                Text("第一学期").tag(3)
                Text("第二学期").tag(12)
                Text("第三学期").tag(16)
            }
        } label: {
            HStack(spacing: 4) {
                Text(shortDisplayName)
                    .font(.subheadline)
                Image(systemName: "chevron.down")
                    .font(.caption2.bold())
            }
        }
    }

    private var shortDisplayName: String {
        let termName: String
        switch term.term {
        case 3: termName = "第一学期"
        case 12: termName = "第二学期"
        case 16: termName = "第三学期"
        default: termName = "学期 \(term.term)"
        }
        return "\(term.year)-\(term.year + 1) \(termName)"
    }

    private var yearOptions: [Int] {
        let current = AcademicTerm.current().year
        return Array((current - 4)...(current + 1))
    }
}

/// 课表页：按星期分组的课程列表，可切换学年学期，下拉刷新。
/// TODO: “按周次筛选”是简单版预留，后续可解析 zcd 周次字符串做当前周过滤。
struct ScheduleView: View {
    @Environment(AuthState.self) private var authState

    @State private var term = AcademicTerm.current()
    @State private var courses: [CourseItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                content
            }
            .navigationTitle("课表")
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
        if isLoading && courses.isEmpty {
            LoadingStateView(text: "正在加载课表…")
        } else if let errorMessage, courses.isEmpty {
            ErrorStateView(message: errorMessage) {
                Task { await load() }
            }
        } else if courses.isEmpty {
            ContentUnavailableView(
                "暂无课程",
                systemImage: "calendar.badge.exclamationmark",
                description: Text("\(term.displayName) 没有查到课程安排")
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(groupedCourses, id: \.weekday) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(group.title)
                                .font(.headline)
                            ForEach(group.courses) { course in
                                courseCard(course)
                            }
                        }
                    }
                }
                .padding()
                // 给悬浮底栏留出空间，避免最后一张卡片被遮住
                .padding(.bottom, 60)
            }
            .refreshable {
                await load()
            }
        }
    }

    private func courseCard(_ course: CourseItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(course.name.isEmpty ? "未命名课程" : course.name)
                .font(.headline)
            if !course.sections.isEmpty || !course.weeks.isEmpty {
                Text([course.weeks, course.sections].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 16) {
                if !course.teacher.isEmpty {
                    Label(course.teacher, systemImage: "person")
                }
                if !course.room.isEmpty {
                    Label(course.room, systemImage: "mappin.and.ellipse")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private var groupedCourses: [(weekday: Int, title: String, courses: [CourseItem])] {
        let groups = Dictionary(grouping: courses) { $0.weekday }
        return groups.keys.sorted().map { weekday in
            let title = weekday == 0 ? "时间待定" : (groups[weekday]?.first?.weekdayName ?? "周\(weekday)")
            return (weekday, title, groups[weekday] ?? [])
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            courses = try await JWXTClient.shared.fetchSchedule(term: term)
        } catch let error as JWXTError where error == .sessionExpired {
            authState.handleSessionExpired()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
