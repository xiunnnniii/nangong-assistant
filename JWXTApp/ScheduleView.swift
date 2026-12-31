import SwiftUI
import EventKit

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
    @State private var showCalendarImport = false
    @State private var globalTimes: [String: SectionTime] = [:]
    @State private var timeOverrides: [String: SectionTime] = [:]
    @State private var now = Date()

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
                // 分段选择器放进滚动内容顶部：下滑时大标题能正常缩回
                // 导航栏居中变小（之前固定在 VStack 顶部会挡住这个效果），
                // 选择器与下方内容留足间距保持对称。
                ScrollView {
                    VStack(spacing: 18) {
                        Picker("范围", selection: Binding(
                            get: { segment },
                            set: { segmentRaw = $0.rawValue }
                        )) {
                            ForEach(Segment.allCases, id: \.self) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.top, 6)

                        content
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 76)
                }
                .refreshable {
                    await load()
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
        .sheet(isPresented: $showCalendarImport) {
            CalendarImportView(courses: courses, currentWeek: currentWeek)
        }
        .onAppear {
            globalTimes = SectionTimes.loadGlobal()
            timeOverrides = SectionTimes.loadOverrides()
            now = Date()
        }
        .task {
            // 每 30 秒刷新一次「还有多久上课/下课」
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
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
            LazyVStack(alignment: .leading, spacing: 20) {
                Button {
                    showCalendarImport = true
                } label: {
                    Label("写入日历日程", systemImage: "calendar.badge.plus")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glassProminent)
                ForEach(groupedCourses, id: \.weekday) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(group.title)
                            .font(.headline)
                        ForEach(group.courses) { course in
                            courseCard(course, date: group.weekday == todayWeekday
                                       && course.isInWeek(currentWeek) ? Date() : nil)
                        }
                    }
                }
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
            .frame(maxWidth: .infinity, minHeight: 320)
        } else {
            LazyVStack(alignment: .leading, spacing: 14) {
                Text("\(offset == 0 ? "今天" : "明天") · 第 \(currentWeek + (todayWeekday + offset > 7 ? 1 : 0)) 周 · \(dayCourses.count) 门课")
                    .font(.headline)
                ForEach(dayCourses) { course in
                    courseCard(course, date: Calendar.current.date(
                        byAdding: .day, value: offset, to: Date()))
                }
            }
        }
    }

    /// 某门课的实际时间：单独设置过的用独立时间，否则用全局节次时间。
    private func time(for course: CourseItem) -> SectionTime {
        timeOverrides[SectionTimes.courseKey(course)]
            ?? SectionTimes.globalTime(forSectionStart: course.sectionStart, in: globalTimes)
    }

    /// 上课/下课倒计时文案；date 为这节课所在日期，nil 表示不显示倒计时。
    private func countdownText(for course: CourseItem, date: Date?) -> (text: String, color: Color)? {
        guard let date else { return nil }
        let time = time(for: course)
        let calendar = Calendar.current
        guard let start = calendar.date(bySettingHour: time.startMinute / 60,
                                        minute: time.startMinute % 60, second: 0, of: date),
              let end = calendar.date(bySettingHour: time.endMinute / 60,
                                      minute: time.endMinute % 60, second: 0, of: date)
        else { return nil }
        if now < start {
            let minutes = Int(start.timeIntervalSince(now) / 60)
            return ("还有 \(durationText(minutes))上课", minutes <= 30 ? .orange : .secondary)
        } else if now < end {
            let minutes = Int(end.timeIntervalSince(now) / 60)
            return ("正在上课，还有 \(durationText(minutes))下课", .green)
        } else {
            return ("已下课", .secondary)
        }
    }

    private func durationText(_ minutes: Int) -> String {
        if minutes < 1 { return "不到 1 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        if minutes < 24 * 60 {
            let rest = minutes % 60
            return rest == 0 ? "\(minutes / 60) 小时" : "\(minutes / 60) 小时 \(rest) 分钟"
        }
        let hours = (minutes % (24 * 60)) / 60
        return hours == 0 ? "\(minutes / (24 * 60)) 天" : "\(minutes / (24 * 60)) 天 \(hours) 小时"
    }

    private func courseCard(_ course: CourseItem, date: Date?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(course.name.isEmpty ? "未命名课程" : course.name)
                    .font(.headline)
                Spacer()
                if let countdown = countdownText(for: course, date: date) {
                    Text(countdown.text)
                        .font(.caption.bold())
                        .foregroundStyle(countdown.color)
                }
            }
            Label(time(for: course).displayText, systemImage: "clock")
                .font(.subheadline)
                .foregroundStyle(.secondary)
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

// MARK: - 写入日历

/// 一节课的起止时间（一天内的分钟数），方便存 UserDefaults。
struct SectionTime: Codable, Equatable {
    var startMinute: Int
    var endMinute: Int

    var displayText: String {
        String(format: "%02d:%02d–%02d:%02d",
               startMinute / 60, startMinute % 60, endMinute / 60, endMinute % 60)
    }
}

/// 节次时间设置：全局节次组时间 + 单门课独立时间，
/// 「我的」页设置、课表显示、日历导入共用同一份存储。
enum SectionTimes {
    static let globalKey = "calendar.globalSectionTimes"
    static let overrideKey = "calendar.courseTimeOverrides"

    /// 节次组：起始节、显示名、默认时间。
    static let groups: [(start: Int, label: String, fallback: SectionTime)] = [
        (1, "第 1-2 节", SectionTime(startMinute: 8 * 60, endMinute: 9 * 60 + 40)),
        (3, "第 3-4 节", SectionTime(startMinute: 10 * 60, endMinute: 11 * 60 + 40)),
        (5, "第 5-6 节", SectionTime(startMinute: 14 * 60, endMinute: 15 * 60 + 40)),
        (7, "第 7-8 节", SectionTime(startMinute: 16 * 60, endMinute: 17 * 60 + 40)),
        (9, "第 9-10 节", SectionTime(startMinute: 19 * 60, endMinute: 20 * 60 + 40)),
    ]

    static func loadGlobal() -> [String: SectionTime] {
        guard let data = UserDefaults.standard.data(forKey: globalKey),
              let decoded = try? JSONDecoder().decode([String: SectionTime].self, from: data)
        else { return [:] }
        return decoded
    }

    static func loadOverrides() -> [String: SectionTime] {
        guard let data = UserDefaults.standard.data(forKey: overrideKey),
              let decoded = try? JSONDecoder().decode([String: SectionTime].self, from: data)
        else { return [:] }
        return decoded
    }

    static func saveGlobal(_ times: [String: SectionTime]) {
        if let data = try? JSONEncoder().encode(times) {
            UserDefaults.standard.set(data, forKey: globalKey)
        }
    }

    static func saveOverrides(_ times: [String: SectionTime]) {
        if let data = try? JSONEncoder().encode(times) {
            UserDefaults.standard.set(data, forKey: overrideKey)
        }
    }

    /// 某起始节对应的全局时间。
    static func globalTime(forSectionStart start: Int,
                           in times: [String: SectionTime]) -> SectionTime {
        let group = groups.last { start >= $0.start } ?? groups[0]
        return times[String(group.start)] ?? group.fallback
    }

    static func courseKey(_ course: CourseItem) -> String {
        "\(course.name)|\(course.weekday)|\(course.sections)"
    }
}

/// 把全部课表写入系统日历：创建独立的「南工助手课表」日历，
/// 全局按节次组（1-2 节、3-4 节…）设时间，单门课可开启
/// 「单独设置」不受全局时间影响。设置都会记住，下次打开沿用。
struct CalendarImportView: View {
    let courses: [CourseItem]
    let currentWeek: Int

    @Environment(\.dismiss) private var dismiss

    /// 节次组起始节 -> 全局时间。键为 "1"/"3"/"5"/"7"/"9"。
    @State private var globalTimes: [String: SectionTime] = [:]
    /// 单门课的独立时间，键为 课程名|星期|节次；有值即表示单独设置。
    @State private var overrides: [String: SectionTime] = [:]
    @State private var firstMonday: Date = Date()
    @State private var lastWeek: Int = 18
    @State private var isImporting = false
    @State private var resultMessage: String?
    @State private var errorMessage: String?

    private static let calendarTitle = "南工助手课表"
    private static var groups: [(start: Int, label: String, fallback: SectionTime)] {
        SectionTimes.groups
    }

    /// 去重后的课程（同名同星期同节次视为同一门），按星期、节次排序。
    private var uniqueCourses: [CourseItem] {
        var seen = Set<String>()
        return courses
            .filter { $0.weekday >= 1 && $0.weekday <= 7 }
            .sorted { ($0.weekday, $0.sectionStart) < ($1.weekday, $1.sectionStart) }
            .filter { seen.insert(courseKey($0)).inserted }
    }

    private func courseKey(_ course: CourseItem) -> String {
        SectionTimes.courseKey(course)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("学期") {
                    DatePicker("第一周周一", selection: $firstMonday, displayedComponents: .date)
                    Stepper("导入到第 \(lastWeek) 周", value: $lastWeek, in: 1...25)
                }

                Section {
                    ForEach(Self.groups, id: \.start) { group in
                        timeRow(label: group.label,
                                time: binding(forGroup: group.start, fallback: group.fallback))
                    }
                } header: {
                    Text("全局节次时间")
                } footer: {
                    Text("所有课默认按这里的时间导入；下面单独设置过的课不受影响。")
                }

                Section {
                    ForEach(uniqueCourses) { course in
                        overrideRow(course)
                    }
                } header: {
                    Text("单门课单独设置")
                } footer: {
                    Text("打开「单独设置」的课使用自己的时间，不受上面全局节次时间的影响。")
                }

                Section {
                    Button {
                        Task { await importToCalendar() }
                    } label: {
                        if isImporting {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("正在导入…")
                            }
                        } else {
                            Label("创建日历并导入", systemImage: "calendar.badge.plus")
                        }
                    }
                    .disabled(isImporting || uniqueCourses.isEmpty)

                    if let resultMessage {
                        Text(resultMessage).foregroundStyle(.green)
                    }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                } footer: {
                    Text("会创建独立的「\(Self.calendarTitle)」日历；重复导入会先清掉该日历在本学期范围内的旧日程，不影响你的其他日历。")
                }
            }
            .navigationTitle("写入日历")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear(perform: loadSettings)
        }
    }

    // MARK: 时间行

    private func timeRow(label: String, time: Binding<SectionTime>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.bold())
            HStack {
                DatePicker("开始", selection: minuteBinding(time, isStart: true),
                           displayedComponents: .hourAndMinute)
                    .labelsHidden()
                Text("—").foregroundStyle(.secondary)
                DatePicker("结束", selection: minuteBinding(time, isStart: false),
                           displayedComponents: .hourAndMinute)
                    .labelsHidden()
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func overrideRow(_ course: CourseItem) -> some View {
        let key = courseKey(course)
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(
                get: { overrides[key] != nil },
                set: { on in
                    if on {
                        overrides[key] = globalTime(for: course)
                    } else {
                        overrides[key] = nil
                    }
                    saveSettings()
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(course.name.isEmpty ? "未命名课程" : course.name)
                    Text("\(course.weekdayName) · \(course.sections)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if overrides[key] != nil {
                HStack {
                    Text("单独时间").font(.caption).foregroundStyle(.secondary)
                    DatePicker("开始", selection: minuteBinding(overrideBinding(key), isStart: true),
                               displayedComponents: .hourAndMinute)
                        .labelsHidden()
                    Text("—").foregroundStyle(.secondary)
                    DatePicker("结束", selection: minuteBinding(overrideBinding(key), isStart: false),
                               displayedComponents: .hourAndMinute)
                        .labelsHidden()
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: 绑定与存储

    private func binding(forGroup start: Int, fallback: SectionTime) -> Binding<SectionTime> {
        Binding(
            get: { globalTimes[String(start)] ?? fallback },
            set: { globalTimes[String(start)] = $0; saveSettings() }
        )
    }

    private func overrideBinding(_ key: String) -> Binding<SectionTime> {
        Binding(
            get: { overrides[key] ?? SectionTime(startMinute: 8 * 60, endMinute: 9 * 60 + 40) },
            set: { overrides[key] = $0; saveSettings() }
        )
    }

    /// 分钟数 <-> DatePicker 用的 Date（只取时分）。
    private func minuteBinding(_ time: Binding<SectionTime>, isStart: Bool) -> Binding<Date> {
        Binding(
            get: {
                let minute = isStart ? time.wrappedValue.startMinute : time.wrappedValue.endMinute
                return Calendar.current.date(
                    bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()
                ) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                if isStart {
                    time.wrappedValue.startMinute = minute
                } else {
                    time.wrappedValue.endMinute = minute
                }
            }
        )
    }

    private func globalTime(for course: CourseItem) -> SectionTime {
        SectionTimes.globalTime(forSectionStart: course.sectionStart, in: globalTimes)
    }

    private func loadSettings() {
        globalTimes = SectionTimes.loadGlobal()
        overrides = SectionTimes.loadOverrides()
        // 第一周周一默认按当前周推算：本周周一往前推 (当前周-1) 周
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let weekday = calendar.component(.weekday, from: today)
        let thisMonday = calendar.date(byAdding: .day, value: -((weekday + 5) % 7), to: today) ?? today
        firstMonday = calendar.date(byAdding: .day, value: -7 * max(0, currentWeek - 1),
                                    to: thisMonday) ?? thisMonday
        // 导入周数默认取课表里最大的周次
        let maxWeek = courses.flatMap { $0.weekNumbers }.max() ?? 18
        lastWeek = min(max(maxWeek, currentWeek), 25)
    }

    private func saveSettings() {
        SectionTimes.saveGlobal(globalTimes)
        SectionTimes.saveOverrides(overrides)
    }

    // MARK: 导入

    private func importToCalendar() async {
        isImporting = true
        resultMessage = nil
        errorMessage = nil
        defer { isImporting = false }

        let store = EKEventStore()
        do {
            let granted = try await store.requestFullAccessToEvents()
            guard granted else {
                errorMessage = "没有日历权限，请到系统设置里允许南工助手访问日历。"
                return
            }
        } catch {
            errorMessage = "请求日历权限失败：\(error.localizedDescription)"
            return
        }

        // 找或建独立日历
        let calendar: EKCalendar
        if let existing = store.calendars(for: .event).first(where: { $0.title == Self.calendarTitle }) {
            calendar = existing
        } else {
            // 默认日历所属账号（如某些邮箱账号）可能不允许新建日历，
            // 按 iCloud → 本机 → 其他 CalDAV → 默认账号的顺序逐个尝试。
            var candidates: [EKSource] = []
            func addCandidate(_ source: EKSource?) {
                guard let source,
                      !candidates.contains(where: { $0.sourceIdentifier == source.sourceIdentifier })
                else { return }
                candidates.append(source)
            }
            addCandidate(store.sources.first {
                $0.sourceType == .calDAV && $0.title.localizedCaseInsensitiveContains("icloud")
            })
            addCandidate(store.sources.first { $0.sourceType == .local })
            store.sources.filter { $0.sourceType == .calDAV }.forEach(addCandidate)
            addCandidate(store.defaultCalendarForNewEvents?.source)
            store.sources.forEach(addCandidate)

            var createdCalendar: EKCalendar?
            var lastError: Error?
            for source in candidates {
                let created = EKCalendar(for: .event, eventStore: store)
                created.title = Self.calendarTitle
                created.source = source
                do {
                    try store.saveCalendar(created, commit: true)
                    createdCalendar = created
                    break
                } catch {
                    lastError = error
                    continue
                }
            }
            guard let createdCalendar else {
                errorMessage = "创建日历失败：\(lastError?.localizedDescription ?? "没有可用的日历账号")。可以先在系统日历里手动建一个名为「\(Self.calendarTitle)」的日历，再回来导入。"
                return
            }
            calendar = createdCalendar
        }

        let cal = Calendar.current
        let monday = cal.startOfDay(for: firstMonday)
        guard let rangeEnd = cal.date(byAdding: .day, value: lastWeek * 7, to: monday) else {
            errorMessage = "日期计算失败。"
            return
        }

        // 清掉该日历在本学期范围内的旧日程，避免重复导入叠加
        let oldPredicate = store.predicateForEvents(withStart: monday, end: rangeEnd,
                                                    calendars: [calendar])
        for event in store.events(matching: oldPredicate) {
            try? store.remove(event, span: .thisEvent, commit: false)
        }

        var count = 0
        for course in courses where course.weekday >= 1 && course.weekday <= 7 {
            let time = overrides[courseKey(course)] ?? globalTime(for: course)
            let weeks = course.weekNumbers.isEmpty
                ? Set(1...lastWeek)
                : course.weekNumbers.filter { $0 >= 1 && $0 <= lastWeek }
            for week in weeks {
                guard let day = cal.date(byAdding: .day,
                                         value: (week - 1) * 7 + (course.weekday - 1),
                                         to: monday),
                      let start = cal.date(bySettingHour: time.startMinute / 60,
                                           minute: time.startMinute % 60, second: 0, of: day),
                      let end = cal.date(bySettingHour: time.endMinute / 60,
                                         minute: time.endMinute % 60, second: 0, of: day),
                      end > start else { continue }
                let event = EKEvent(eventStore: store)
                event.calendar = calendar
                event.title = course.name.isEmpty ? "未命名课程" : course.name
                event.startDate = start
                event.endDate = end
                if !course.room.isEmpty { event.location = course.room }
                event.notes = [course.teacher, course.sections, course.weeks,
                               "第 \(week) 周"]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                do {
                    try store.save(event, span: .thisEvent, commit: false)
                    count += 1
                } catch {
                    continue
                }
            }
        }

        do {
            try store.commit()
            resultMessage = "已导入 \(count) 节课到「\(Self.calendarTitle)」日历。"
        } catch {
            errorMessage = "导入失败：\(error.localizedDescription)"
        }
    }
}
