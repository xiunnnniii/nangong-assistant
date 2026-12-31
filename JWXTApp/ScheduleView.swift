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

/// 课表页：今天 / 明天 / 全部三个分段，优先展示今天和明天的课，
/// 全部为按星期分组的完整课表。可切换学年学期，下拉刷新。
///
/// 当前周数由用户在左上角设置并记住（AppStorage）：记下设置的周数和设置日期，
/// 之后按自然周自动往后推（过一周自动 +1），不用每周手动改。
struct ScheduleView: View {
    @Environment(AuthState.self) private var authState

    private enum Segment: String, CaseIterable {
        case today = "今天"
        case tomorrow = "明天"
        case all = "全部"
    }

    @AppStorage("schedule.segment") private var segmentRaw = Segment.today.rawValue
    /// 用户设置的周数（设置当天是第几周），0 表示还没设置过。
    @AppStorage("schedule.baseWeek") private var baseWeek = 0
    /// 设置周数时的日期（timeIntervalSince1970）。
    @AppStorage("schedule.baseWeekDate") private var baseWeekDate = 0.0

    @State private var term = AcademicTerm.current()
    @State private var courses: [CourseItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var segment: Segment {
        Segment(rawValue: segmentRaw) ?? .today
    }

    /// 当前是第几周：设置周数 + 设置以来经过的整周数。
    /// 还没设置过时默认第 1 周，用户点左上角改一次即可，之后自动推进。
    private var currentWeek: Int {
        guard baseWeek > 0, baseWeekDate > 0 else { return 1 }
        let calendar = Calendar.current
        let setDay = calendar.startOfDay(for: Date(timeIntervalSince1970: baseWeekDate))
        let today = calendar.startOfDay(for: Date())
        let days = calendar.dateComponents([.day], from: setDay, to: today).day ?? 0
        // 以周一为一周起点对齐：先把两个日期都退到所在周的周一再算周差
        func monday(of date: Date) -> Date {
            let weekday = calendar.component(.weekday, from: date) // 1=周日
            let offset = (weekday + 5) % 7 // 距周一的天数
            return calendar.date(byAdding: .day, value: -offset, to: date) ?? date
        }
        let weekDiff = (calendar.dateComponents([.day], from: monday(of: setDay),
                                                to: monday(of: today)).day ?? 0) / 7
        _ = days
        return max(1, baseWeek + weekDiff)
    }

    private func setCurrentWeek(_ week: Int) {
        baseWeek = week
        baseWeekDate = Date().timeIntervalSince1970
    }

    /// 今天是周几（1=周一 ... 7=周日）。
    private var todayWeekday: Int {
        let weekday = Calendar.current.component(.weekday, from: Date()) // 1=周日
        return (weekday + 5) % 7 + 1
    }

    /// 某天（今天偏移 offset 天）的课程：按星期和周次过滤，按节次排序。
    private func courses(onDayOffset offset: Int) -> [CourseItem] {
        let weekday = (todayWeekday - 1 + offset) % 7 + 1
        // 明天如果是周一，说明跨周了，周数 +1
        let week = currentWeek + (todayWeekday + offset > 7 ? 1 : 0)
        return courses
            .filter { $0.weekday == weekday && $0.isInWeek(week) }
            .sorted { $0.sectionStart < $1.sectionStart }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                VStack(spacing: 0) {
                    Picker("范围", selection: Binding(
                        get: { segment },
                        set: { segmentRaw = $0.rawValue }
                    )) {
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
            .navigationTitle("课表")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    weekPicker
                }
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
        } else if segment != .all {
            dayContent(offset: segment == .today ? 0 : 1)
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


    /// 左上角当前周选择器：点开选第几周，设置会被记住并按周自动推进。
    /// 工具栏按钮系统自动加玻璃背景，不要再叠 glassEffect。
    private var weekPicker: some View {
        Menu {
            Picker("当前周", selection: Binding(
                get: { currentWeek },
                set: { setCurrentWeek($0) }
            )) {
                ForEach(1...20, id: \.self) { week in
                    Text("第 \(week) 周").tag(week)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("第 \(currentWeek) 周")
                    .font(.subheadline)
                Image(systemName: "chevron.down")
                    .font(.caption2.bold())
            }
        }
    }

    /// 今天/明天视图：只显示当天（按当前周过滤）的课，按节次排序。
    @ViewBuilder
    private func dayContent(offset: Int) -> some View {
        let dayCourses = courses(onDayOffset: offset)
        if dayCourses.isEmpty {
            ContentUnavailableView(
                offset == 0 ? "今天没课" : "明天没课",
                systemImage: "cup.and.saucer",
                description: Text("第 \(currentWeek) 周\(offset == 0 ? "今天" : "明天")没有安排课程，左上角可校准当前周数")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    Text("\(offset == 0 ? "今天" : "明天") · 第 \(currentWeek + (todayWeekday + offset > 7 ? 1 : 0)) 周 · \(dayCourses.count) 门课")
                        .font(.headline)
                    ForEach(dayCourses) { course in
                        courseCard(course)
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
