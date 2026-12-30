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
}

/// 一条考试安排（字段来自正方考试查询 items 的常见字段名）。
struct ExamItem: Identifiable {
    let id = UUID()
    var courseName: String  // kcmc 课程名称
    var examName: String    // ksmc 考试名称，如 "期末考试"
    var time: String        // kssj 考试时间
    var room: String        // cdmc 考场
    var seat: String        // zwh 座位号
    var campus: String      // xqmc 校区，可能为空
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
