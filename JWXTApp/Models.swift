import Foundation

/// 学年学期。正方教务的 xqm 编码：3 = 第一学期，12 = 第二学期，16 = 第三学期。
/// 其中 3 已登录核实（2026-12-31：课表页学期下拉显示「1」的 option value=3）；
/// 12 / 16 为正方常见值，JSON 参数未抓包，待真机验证。
struct AcademicTerm: Equatable {
    var year: Int   // xnm，例如 2025 表示 2025-2026 学年
    var term: Int   // xqm，见上方注释

    var displayName: String {
        let termName: String
        switch term {
        case 3: termName = "第一学期"
        case 12: termName = "第二学期"
        case 16: termName = "第三学期"
        default: termName = "学期 \(term)"
        }
        return "\(year)-\(year + 1) 学年 \(termName)"
    }

    /// 按当前日期推算默认学期（注意不要直接用教务页面默认打开的学期：
    /// 2026 年 12 月页面默认跳到 2026-2027 学年第 2 学期，那时课表为空，
    /// 正确默认应是第 1 学期，即 xnm=2026、xqm=3）：
    /// - 9~12 月：当年学年第 1 学期；
    /// - 1 月：上一年学年第 1 学期末（寒假前仍在第 1 学期）；
    /// - 2~6 月：上一年学年第 2 学期；
    /// - 7~8 月：上一年学年第 3/短学期（课表下拉已核实有 1/2/3 三个学期；
    ///   若本校暑期无短学期课程，列表会为空，用户可手动切回第 2 学期）。
    static func current(date: Date = Date()) -> AcademicTerm {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        switch month {
        case 9...12:
            return AcademicTerm(year: year, term: 3)
        case 1:
            return AcademicTerm(year: year - 1, term: 3)
        case 2...6:
            return AcademicTerm(year: year - 1, term: 12)
        default: // 7~8 月，暑期短学期
            return AcademicTerm(year: year - 1, term: 16)
        }
    }
}

/// 课表中的一门课（字段来自正方 kbList 的常见字段名，解析时宽容处理，缺失不崩）。
struct CourseItem: Identifiable {
    let id = UUID()
    var name: String        // kcmc 课程名称
    var teacher: String     // xm 教师姓名
    var room: String        // cdmc 上课地点
    var weekday: Int        // xqj 星期几（1=周一 ... 7=周日），解析不到为 0
    var sections: String    // jcs 节次，如 "1-2节"
    var weeks: String       // zcd 周次，如 "1-16周"
    var className: String   // jxbmc 教学班名称，可能为空

    var weekdayName: String {
        ["", "周一", "周二", "周三", "周四", "周五", "周六", "周日"][min(max(weekday, 0), 7)]
    }

    /// 解析周次字符串 zcd 包含的所有周，如 "1-16周"、"1,3,5周"、
    /// "2-16周(双)"（双周）、"1-15周(单)"（单周）。解析不到返回空集，
    /// 调用方应把空集当作「每周都有」处理，避免把课误过滤掉。
    var weekNumbers: Set<Int> {
        var result: Set<Int> = []
        let text = weeks
        // 区间，如 1-16
        if let regex = try? NSRegularExpression(pattern: #"(\d+)\s*[-~]\s*(\d+)"#) {
            let nsText = text as NSString
            for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
                if let start = Int(nsText.substring(with: match.range(at: 1))),
                   let end = Int(nsText.substring(with: match.range(at: 2))),
                   start <= end, end - start < 40 {
                    result.formUnion(start...end)
                }
            }
        }
        // 单个数字（去掉区间后剩下的），如 1,3,5
        let withoutRanges = text.replacingOccurrences(
            of: #"\d+\s*[-~]\s*\d+"#, with: " ", options: .regularExpression
        )
        if let regex = try? NSRegularExpression(pattern: #"\d+"#) {
            let nsText = withoutRanges as NSString
            for match in regex.matches(in: withoutRanges,
                                       range: NSRange(location: 0, length: nsText.length)) {
                if let value = Int(nsText.substring(with: match.range)), value <= 30 {
                    result.insert(value)
                }
            }
        }
        // 单双周过滤
        if text.contains("双") {
            result = result.filter { $0 % 2 == 0 }
        } else if text.contains("单") {
            result = result.filter { $0 % 2 == 1 }
        }
        return result
    }

    /// 这门课在第 week 周是否上课。周次解析不到时默认上，避免误过滤。
    func isInWeek(_ week: Int) -> Bool {
        let numbers = weekNumbers
        return numbers.isEmpty || numbers.contains(week)
    }

    /// 起始节次（从 jcs 如 "1-2节" 取第一个数字），用于当天课程排序。
    var sectionStart: Int {
        let digits = sections.prefix { !$0.isNumber }
        let number = sections.dropFirst(digits.count).prefix { $0.isNumber }
        return Int(number) ?? 99
    }
}

/// 一条考试安排（字段来自正方考试查询 items 的常见字段名）。
struct ExamItem: Identifiable {
    let id = UUID()
    var courseName: String  // kcmc 课程名称
    var examName: String    // ksmc 考试名称，如 "期末考试"
    var time: String        // kssj 考试时间，如 "2027-01-05 09:00-11:00"
    var room: String        // cdmc 考场
    var seat: String        // zwh 座位号
    var campus: String      // xqmc 校区，可能为空

    /// 从 kssj 文本里解析考试日期（取第一个 yyyy-MM-dd，兼容 / 分隔）。
    /// 解析不到返回 nil，排序时排到最后。
    var examDate: Date? {
        let pattern = #"(\d{4})[-/](\d{1,2})[-/](\d{1,2})"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: time, range: NSRange(time.startIndex..., in: time)),
              match.numberOfRanges == 4 else {
            return nil
        }
        let nsTime = time as NSString
        var components = DateComponents()
        components.year = Int(nsTime.substring(with: match.range(at: 1)))
        components.month = Int(nsTime.substring(with: match.range(at: 2)))
        components.day = Int(nsTime.substring(with: match.range(at: 3)))
        return Calendar.current.date(from: components)
    }

    /// 距离考试还有多少天（按自然日算：今天考 = 0，明天考 = 1，已结束为负数）。
    var daysUntilExam: Int? {
        guard let examDate else { return nil }
        let calendar = Calendar.current
        return calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: Date()),
            to: calendar.startOfDay(for: examDate)
        ).day
    }

    /// 倒计时文案，如「今天考试」「明天考试」「还有 5 天」「已结束」。
    var countdownText: String? {
        guard let days = daysUntilExam else { return nil }
        switch days {
        case 0: return "今天考试"
        case 1: return "明天考试"
        case 2...: return "还有 \(days) 天"
        default: return "已结束"
        }
    }

    /// 是否已经考完（日期在今天之前）。
    var isFinished: Bool {
        (daysUntilExam ?? 0) < 0
    }
}

/// 一条成绩记录（正方成绩查询 items 字段，gnmkdm=N305005）。
struct GradeItem: Identifiable {
    let id = UUID()
    var courseName: String  // kcmc 课程名称
    var grade: String       // cj 成绩（可能是分数，也可能是优秀/良好等等级）
    var credit: String      // xf 学分
    var gradePoint: String  // jd 绩点
    var teacher: String     // jsxm 教师姓名
    var category: String    // kclbmc 课程类别
    var nature: String      // kcxzmc 课程性质
    var examNature: String  // ksxz 考试性质，如正常考试/补考
    var teachingClassID: String = ""  // jxb_id 教学班 ID，查成绩分项要用

    var creditValue: Double { Double(credit) ?? 0 }
    var gradePointValue: Double? { Double(gradePoint) }
    /// 是否不及格（数字成绩 < 60）。
    var isFailed: Bool {
        if let score = Double(grade) { return score < 60 }
        return grade.contains("不及格") || grade == "不合格"
    }
}

/// 成绩分项（平时分/考试分等构成）：分项名、占比、得分。
struct GradeDetailItem: Identifiable {
    let id = UUID()
    var name: String   // 如 平时成绩 / 期末成绩
    var ratio: String  // 占比，如 40（%）
    var score: String  // 该分项得分
}

/// 从教务系统的时间文本里解析日期，用于排序。
/// 兼容 "2026-12-31 10:00:00"、"2026/12/31"、"2026年12月31日" 等格式；
/// 解析不到返回 nil，排序时排到最后。
func parseJWXTDate(_ text: String) -> Date? {
    let pattern = #"(\d{4})[-/年](\d{1,2})[-/月](\d{1,2})日?(?:\s+(\d{1,2}):(\d{1,2})(?::(\d{1,2}))?)?"#
    guard let regex = try? NSRegularExpression(pattern: pattern),
          let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          match.numberOfRanges == 7 else {
        return nil
    }
    let nsText = text as NSString
    func group(_ index: Int) -> Int? {
        let range = match.range(at: index)
        guard range.location != NSNotFound else { return nil }
        return Int(nsText.substring(with: range))
    }
    var components = DateComponents()
    components.year = group(1)
    components.month = group(2)
    components.day = group(3)
    components.hour = group(4) ?? 0
    components.minute = group(5) ?? 0
    components.second = group(6) ?? 0
    return Calendar.current.date(from: components)
}

/// 一条消息（「消息概览」/xtgl/index_cxDbsy.html?flag=1，入口已登录核实 2026-12-31）。
/// 表格字段：消息名称 / 消息内容 / 对应角色 / 创建时间；JSON 字段名为宽容尝试，未抓包验证。
struct MessageItem: Identifiable {
    let id = UUID()
    var title: String    // 消息名称（xxmc）
    var summary: String  // 消息内容（xxnr）
    var role: String     // 对应角色（jsmc），可能为空
    var date: String     // 创建时间（cjsj）
}

/// 一条通知（新闻列表 /xtgl/xwck_cxMoreXwList.html，入口已登录核实 2026-12-31）。
/// 表格字段：新闻标题 / 发布人 / 发布时间；JSON 字段名为宽容尝试，未抓包验证。
struct NoticeItem: Identifiable {
    let id = UUID()
    var title: String      // 新闻标题（xwbt）
    var publisher: String  // 发布人（fbr），可能为空
    var date: String       // 发布时间（fbsj）
}

/// 个人信息（字段来自正方个人信息接口的常见字段名）。
struct StudentProfile {
    var name: String = ""       // xm 姓名
    var studentID: String = ""  // xh 学号
    var className: String = ""  // bjmc 班级名称
    var majorName: String = ""  // zymc 专业名称
    var collegeName: String = "" // jgmc 学院/机构名称
    var grade: String = ""      // njdm_id 年级
}
