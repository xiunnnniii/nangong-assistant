import Foundation

/// 教务系统接口配置。所有路径和 gnmkdm 集中放在这里。
///
/// 核实状态（2026-12-31 登录南昌工学院正方教务 V9.0 只读勘察）：
/// 课表 / 考试 / 个人信息的入口页与 gnmkdm、消息与通知的入口页均已登录核实；
/// 但浏览器看不到网络请求明细，JSON 数据接口的请求参数名与响应结构未抓包验证，
/// 课表 / 考试 / 个人信息的数据接口路径仍是正方常见值，JSON 结构待真机验证。
struct JWXTConfig {
    /// 教务系统根地址（不含具体页面）。凭据只会发往这个域名。
    var baseURL = URL(string: "https://jwxt.ncpu.edu.cn:8088/jwglxt")!

    // 各功能模块代码（gnmkdm），已登录核实（2026-12-31）：
    var scheduleGnmkdm = "N2151"    // 学生课表查询，入口 /kbcx/xskbcx_cxXskbcxIndex.html
    var examGnmkdm = "N358105"      // 学生考试查询，入口 /kwgl/kscx_cxXsksxxIndex.html
    var profileGnmkdm = "N100801"   // 个人信息，入口 /xsxxxggl/xsgrxxwh_cxXsgrxx.html
    var gradeGnmkdm = "N305005"     // 学生成绩查询，入口 /cjcx/cjcx_cxXsgrcj.html

    /// 消息入口（已登录核实 2026-12-31）：「消息概览」页，无 gnmkdm。
    /// 表格字段：消息名称 / 消息内容 / 对应角色 / 创建时间。
    var messagePath = "xtgl/index_cxDbsy.html"
    /// 通知入口（已登录核实 2026-12-31）：新闻列表页，无 gnmkdm。
    /// 表格字段：新闻标题 / 发布人 / 发布时间。
    var noticePath = "xtgl/xwck_cxMoreXwList.html"
}

enum JWXTError: LocalizedError {
    case sessionExpired
    case loginFailed(String)
    case captchaRequired
    case badResponse(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .sessionExpired:
            return "登录已过期，请重新登录"
        case .loginFailed(let message):
            return message
        case .captchaRequired:
            return "学校要求输入验证码，请填写验证码后重试"
        case .badResponse(let message):
            return message
        case .network(let message):
            return "网络请求失败：\(message)"
        }
    }
}

/// 教务系统网络层：URLSession + HTTPCookieStorage 保持 JSESSIONID / route 等会话 Cookie。
///
/// 安全约定：学号密码只发往 JWXTConfig.baseURL 指向的学校教务域名；
/// 密码在发送前用服务器公钥 RSA 加密（见 RSAEncryptor），本机只存 Keychain（见 KeychainStore）。
final class JWXTClient {
    static let shared = JWXTClient()

    var config = JWXTConfig()
    private let session: URLSession

    init(config: JWXTConfig = JWXTConfig()) {
        self.config = config
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = HTTPCookieStorage.shared
        configuration.httpCookieAcceptPolicy = .always
        configuration.httpShouldSetCookies = true
        configuration.timeoutIntervalForRequest = 20
        // 模拟浏览器 UA，部分教务系统会按 UA 做拦截。TODO: 如被拦截，抓包核对所需请求头。
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
        ]
        self.session = URLSession(configuration: configuration)
    }

    // MARK: - 登录

    /// 正方常见登录流程：
    /// 1. GET /xtgl/login_slogin.html，从 HTML 解析 csrftoken，同时拿到会话 Cookie；
    /// 2. GET /xtgl/login_getPublicKey.html 取 RSA 公钥 modulus/exponent（base64）；
    /// 3. POST /xtgl/login_slogin.html 提交表单（mm 为 RSA 密文，出现两次）；
    /// 4. 成功时服务器重定向到首页（index），失败时回到登录页并带错误提示。
    ///
    /// - Parameter captcha: 验证码（yzm）。登录页初次打开通常没有验证码；
    ///   TODO: 若本校在多次失败后弹出验证码，需要在登录页加载验证码图片
    ///   （正方常见路径 /kaptcha，需抓包核实）并把用户输入传到这里。
    func login(username: String, password: String, captcha: String? = nil) async throws {
        // 1. 打开登录页，解析 csrftoken
        let loginPage = try await getString(path: "xtgl/login_slogin.html")
        guard let csrftoken = Self.parseCSRFToken(from: loginPage) else {
            throw JWXTError.badResponse("登录页里没找到 csrftoken，登录流程可能与正方默认不同，需抓包核实")
        }

        // 2. 取 RSA 公钥
        let keyJSON = try await getJSON(path: "xtgl/login_getPublicKey.html")
        guard let modulus = keyJSON["modulus"] as? String,
              let exponent = keyJSON["exponent"] as? String else {
            throw JWXTError.badResponse("没拿到登录加密公钥（modulus/exponent），需抓包核实接口返回")
        }
        let encryptedPassword = try RSAEncryptor.encrypt(
            password,
            modulusBase64: modulus,
            exponentBase64: exponent
        )

        // 3. 提交登录表单。字段为正方常见默认值，TODO 待抓包核实。
        var fields: [(String, String)] = [
            ("csrftoken", csrftoken),
            ("language", "zh_CN"),
            ("yhm", username),
            ("mm", encryptedPassword),
            ("mm", encryptedPassword), // 正方表单里 mm 出现两次，照抄
            ("ydType", "")
        ]
        if let captcha, !captcha.isEmpty {
            fields.append(("yzm", captcha))
        }
        let (body, finalURL) = try await postForm(path: "xtgl/login_slogin.html", fields: fields)

        // 4. 判断成败：成功会重定向到首页；失败仍停留在登录页并显示提示。
        let finalPath = finalURL?.path ?? ""
        if finalPath.contains("index") {
            return
        }
        if let tip = Self.parseLoginTip(from: body), !tip.isEmpty {
            if tip.contains("验证码") {
                throw JWXTError.captchaRequired
            }
            throw JWXTError.loginFailed(tip)
        }
        if body.contains("csrftoken") || finalPath.contains("login_slogin") {
            throw JWXTError.loginFailed("登录失败，请检查学号和密码")
        }
        // 既没回到登录页也没有明确提示时，暂视为成功，后续接口若返回登录页会触发会话过期处理。
    }

    /// 退出登录：清掉教务域名的 Cookie。TODO: 正方退出路径常见为 /xtgl/login_logoutAccount.html，可抓包核实后补一次请求。
    func logout() {
        if let cookies = HTTPCookieStorage.shared.cookies(for: config.baseURL) {
            for cookie in cookies {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
    }

    // MARK: - 课表

    /// 学生个人课表。入口页 /kbcx/xskbcx_cxXskbcxIndex.html?gnmkdm=N2151 已登录核实（2026-12-31）；
    /// 学期下拉显示 1/2/3，其中「1」的 option value=3，与 xqm 3=第一学期一致。
    /// 数据接口 POST /kbcx/xskbcx_cxXsgrkb.html?gnmkdm=N2151（参数 xnm/xqm/kzlx=ck，解析 kbList）
    /// 为正方常见值，JSON 结构待真机验证。
    func fetchSchedule(term: AcademicTerm) async throws -> [CourseItem] {
        let json = try await postJSON(
            path: "kbcx/xskbcx_cxXsgrkb.html",
            query: ["gnmkdm": config.scheduleGnmkdm],
            fields: [
                ("xnm", String(term.year)),
                ("xqm", String(term.term)),
                ("kzlx", "ck")
            ]
        )
        let list = Self.dictArray(json["kbList"])
        return list.map { item in
            CourseItem(
                name: Self.string(item, ["kcmc"]),
                teacher: Self.string(item, ["xm"]),
                room: Self.string(item, ["cdmc"]),
                weekday: Int(Self.string(item, ["xqj"])) ?? 0,
                sections: Self.string(item, ["jcs", "jcor"]),
                weeks: Self.string(item, ["zcd"]),
                className: Self.string(item, ["jxbmc"])
            )
        }
    }

    // MARK: - 考试

    /// 学生考试查询。入口页 /kwgl/kscx_cxXsksxxIndex.html?gnmkdm=N358105 已登录核实（2026-12-31），
    /// 查询控件含学年/学期/考试名称/课程名称等，表格含课程名称/考试时间/考试地点/座位号等字段。
    /// 数据接口 POST 同入口 ?doType=query（参数 xnm/xqm 加 queryModel 分页字段，解析 items）
    /// 为正方常见值，JSON 结构待真机验证（尤其分页字段与 ksmcdmb_id 等附加参数）。
    func fetchExams(term: AcademicTerm) async throws -> [ExamItem] {
        let json = try await postJSON(
            path: "kwgl/kscx_cxXsksxxIndex.html",
            query: ["doType": "query", "gnmkdm": config.examGnmkdm],
            fields: [
                ("xnm", String(term.year)),
                ("xqm", String(term.term)),
                ("queryModel.showCount", "100"),
                ("queryModel.currentPage", "1"),
                ("queryModel.sortName", ""),
                ("queryModel.sortOrder", "asc")
            ]
        )
        let list = Self.dictArray(json["items"])
        return list.map { item in
            ExamItem(
                courseName: Self.string(item, ["kcmc"]),
                examName: Self.string(item, ["ksmc"]),
                time: Self.string(item, ["kssj"]),
                room: Self.string(item, ["cdmc"]),
                seat: Self.string(item, ["zwh"]),
                campus: Self.string(item, ["xqmc"])
            )
        }
    }

    // MARK: - 成绩

    /// 学生成绩查询（gnmkdm=N305005 入口已登录核实 2026-12-31）。
    /// 数据接口 POST /cjcx/cjcx_cxXsgrcj.html?doType=query（参数 xnm/xqm 加
    /// queryModel 分页字段，解析 items），字段 kcmc/cj/xf/jd/jsxm/kclbmc/kcxzmc/ksxz
    /// 为正方常见值（开源 zfn_api 同款解析）。主接口无数据时再试
    /// /cjcx/cjcx_cxDgXscj.html 备用接口。
    func fetchGrades(term: AcademicTerm) async throws -> [GradeItem] {
        let fields: [(String, String)] = [
            ("xnm", String(term.year)),
            ("xqm", String(term.term)),
            ("_search", "false"),
            ("queryModel.showCount", "100"),
            ("queryModel.currentPage", "1"),
            ("queryModel.sortName", ""),
            ("queryModel.sortOrder", "asc"),
            ("time", "0")
        ]
        for path in ["cjcx/cjcx_cxXsgrcj.html", "cjcx/cjcx_cxDgXscj.html"] {
            let json = try await postJSON(
                path: path,
                query: ["doType": "query", "gnmkdm": config.gradeGnmkdm],
                fields: fields
            )
            let list = Self.dictArray(json["items"])
            if !list.isEmpty {
                return list.map { item in
                    GradeItem(
                        courseName: Self.string(item, ["kcmc"]),
                        grade: Self.string(item, ["cj"]),
                        credit: Self.string(item, ["xf"]),
                        gradePoint: Self.string(item, ["jd"]),
                        teacher: Self.string(item, ["jsxm"]),
                        category: Self.string(item, ["kclbmc"]),
                        nature: Self.string(item, ["kcxzmc"]),
                        examNature: Self.string(item, ["ksxz"]),
                        teachingClassID: Self.string(item, ["jxb_id"])
                    )
                }
            }
        }
        return []
    }

    /// 成绩分项详情（平时分 / 考试分等构成）。
    /// POST /cjcx/cjcx_cxCjxqGjh.html?gnmkdm=N305005，参数 xnm/xqm/jxb_id，
    /// 返回 HTML 表格（id=subtab）：成绩分项 / 成绩分项比例 / 成绩。
    /// 必须带 gnmkdm，缺了会被正方判非法请求作废会话。教师未录入分项时返回空。
    func fetchGradeDetail(term: AcademicTerm, teachingClassID: String) async throws -> [GradeDetailItem] {
        let (data, _) = try await postRaw(
            path: "cjcx/cjcx_cxCjxqGjh.html",
            query: ["gnmkdm": config.gradeGnmkdm],
            fields: [
                ("xnm", String(term.year)),
                ("xqm", String(term.term)),
                ("jxb_id", teachingClassID)
            ]
        )
        let html = String(data: data, encoding: .utf8) ?? ""
        return Self.parseGradeDetailHTML(html)
    }

    /// 解析成绩分项 HTML 表格行：取每行前 3 个单元格（分项/比例/成绩），
    /// 跳过表头，分项名去掉【】括号，比例去掉 %。
    static func parseGradeDetailHTML(_ html: String) -> [GradeDetailItem] {
        var items: [GradeDetailItem] = []
        for rowHTML in captures(pattern: #"(?is)<tr[^>]*>(.*?)</tr>"#, in: html) {
            let cells = captures(pattern: #"(?is)<td[^>]*>(.*?)</td>"#, in: rowHTML)
                .map { cleanHTMLText($0) }
            guard cells.count >= 3 else { continue }
            let name = cells[0]
                .replacingOccurrences(of: "【", with: "")
                .replacingOccurrences(of: "】", with: "")
                .trimmingCharacters(in: .whitespaces)
            let ratio = cells[1]
                .replacingOccurrences(of: "%", with: "")
                .trimmingCharacters(in: .whitespaces)
            let score = cells[2].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !score.isEmpty,
                  name != "成绩分项", score != "成绩" else { continue }
            items.append(GradeDetailItem(name: name, ratio: ratio, score: score))
        }
        return items
    }

    // MARK: - 消息 / 通知

    /// 消息列表。真实入口 /xtgl/index_cxDbsy.html?flag=1（无 gnmkdm）已登录核实（2026-12-31）：
    /// 标题「消息概览」，有本角色/其他角色页签、待阅/已阅筛选，
    /// 表格字段为消息名称 / 消息内容 / 对应角色 / 创建时间。
    ///
    /// 但 JSON 请求参数名与响应结构未抓包验证，所以这里双路解析：
    /// 先带 queryModel 分页参数 POST（doType=query，正方列表页常见形式），
    /// 响应是 JSON 就按 items/list 宽容解析；响应是 HTML 就解析表格行；
    /// POST 返回的 HTML 里没有表格数据时，再 GET 入口页解析表格兜底。
    /// endpointVerified = true 表示入口已核实，不代表 JSON 结构已验证。
    func fetchMessages() async throws -> (items: [MessageItem], endpointVerified: Bool) {
        let rows = try await fetchListRows(
            path: config.messagePath,
            query: ["flag": "1"],
            jsonKeys: (
                title: ["xxmc", "消息名称", "bt", "title", "xxbt"],
                summary: ["xxnr", "消息内容", "nr", "content"],
                extra: ["jsmc", "对应角色", "jsmc_1", "role"],
                date: ["cjsj", "创建时间", "fbsj", "date"]
            ),
            htmlColumnCount: 4,
            headerMarkers: ["消息名称", "消息内容"]
        )
        let items = rows.map {
            MessageItem(title: $0.title, summary: $0.summary, role: $0.extra, date: $0.date)
        }
        return (items, true)
    }

    /// 通知（新闻）列表。真实入口 /xtgl/xwck_cxMoreXwList.html（无 gnmkdm）已登录核实（2026-12-31），
    /// 表格字段为新闻标题 / 发布人 / 发布时间，有标题查询框和 showCount 分页。
    /// 解析方式与 fetchMessages 相同：JSON 优先，HTML 表格兜底；JSON 结构未抓包验证。
    func fetchNotices() async throws -> (items: [NoticeItem], endpointVerified: Bool) {
        let rows = try await fetchListRows(
            path: config.noticePath,
            query: [:],
            jsonKeys: (
                title: ["xwbt", "新闻标题", "bt", "title", "xxmc"],
                summary: ["fbr", "发布人", "fbrxm", "publisher"],
                extra: [],
                date: ["fbsj", "发布时间", "cjsj", "date"]
            ),
            htmlColumnCount: 3,
            headerMarkers: ["新闻标题", "发布人"]
        )
        let items = rows.map {
            NoticeItem(title: $0.title, publisher: $0.summary, date: $0.date)
        }
        return (items, true)
    }

    /// 列表页通用抓取：先 POST doType=query + queryModel 分页，JSON/HTML 双解析；
    /// POST 的 HTML 里解析不到表格行时，再 GET 入口页解析表格兜底。
    /// 会话过期（返回登录页）直接抛 sessionExpired，让 UI 提示重新登录。
    private func fetchListRows(
        path: String,
        query: [String: String],
        jsonKeys: (title: [String], summary: [String], extra: [String], date: [String]),
        htmlColumnCount: Int,
        headerMarkers: [String]
    ) async throws -> [(title: String, summary: String, extra: String, date: String)] {
        var postQuery = query
        postQuery["doType"] = "query"
        let (data, _) = try await postRaw(
            path: path,
            query: postQuery,
            fields: [
                ("queryModel.showCount", "50"),
                ("queryModel.currentPage", "1"),
                ("queryModel.sortName", ""),
                ("queryModel.sortOrder", "asc")
            ]
        )
        if let rows = Self.parseListResponse(data, jsonKeys: jsonKeys,
                                             htmlColumnCount: htmlColumnCount,
                                             headerMarkers: headerMarkers),
           !rows.isEmpty {
            return rows
        }
        // POST 没拿到数据（可能是页面壳或参数不符）：GET 入口页，解析服务端渲染的表格。
        let html = try await getString(path: path, query: query)
        if Self.looksLikeLoginPage(html) {
            throw JWXTError.sessionExpired
        }
        return Self.parseHTMLTableRows(html, columnCount: htmlColumnCount,
                                       headerMarkers: headerMarkers)
    }

    /// 解析列表响应：先试 JSON（items/list/rows/data 数组），不是 JSON 再按 HTML 表格解析。
    /// 返回 nil 表示既不是可解析的 JSON、HTML 里也没有表格行。
    static func parseListResponse(
        _ data: Data,
        jsonKeys: (title: [String], summary: [String], extra: [String], date: [String]),
        htmlColumnCount: Int,
        headerMarkers: [String]
    ) -> [(title: String, summary: String, extra: String, date: String)]? {
        if let object = try? JSONSerialization.jsonObject(with: data),
           let dict = object as? [String: Any] {
            let list = dictArray(dict["items"]) + dictArray(dict["list"])
                + dictArray(dict["rows"]) + dictArray(dict["data"])
            let rows = list.map { item in
                (title: string(item, jsonKeys.title),
                 summary: string(item, jsonKeys.summary),
                 extra: string(item, jsonKeys.extra),
                 date: string(item, jsonKeys.date))
            }.filter { !$0.title.isEmpty }
            return rows
        }
        let html = String(data: data, encoding: .utf8) ?? ""
        guard html.contains("<") else { return nil }
        let rows = parseHTMLTableRows(html, columnCount: htmlColumnCount,
                                      headerMarkers: headerMarkers)
        return rows.isEmpty ? nil : rows
    }

    /// 解析 HTML 表格行：取每个 <tr> 里的 <td> 文本（去标签、解码实体、压空白），
    /// 跳过表头行与列数不足的行；首列是空/纯数字序号且列数多于预期时去掉首列，
    /// 再按 title/summary/extra/date 的顺序取前 columnCount 列组装。
    static func parseHTMLTableRows(
        _ html: String,
        columnCount: Int,
        headerMarkers: [String]
    ) -> [(title: String, summary: String, extra: String, date: String)] {
        var rows: [(title: String, summary: String, extra: String, date: String)] = []
        for rowHTML in captures(pattern: #"(?is)<tr[^>]*>(.*?)</tr>"#, in: html) {
            var cells = captures(pattern: #"(?is)<td[^>]*>(.*?)</td>"#, in: rowHTML)
                .map { cleanHTMLText($0) }
            guard cells.count >= 2 else { continue }
            // 表头行（td 形式）跳过
            if headerMarkers.contains(where: { marker in cells.contains { $0.contains(marker) } }) {
                continue
            }
            // 去掉序号/复选框首列
            if cells.count > columnCount,
               cells[0].isEmpty || Int(cells[0]) != nil {
                cells.removeFirst()
            }
            guard let title = cells.first, !title.isEmpty else { continue }
            func cell(_ index: Int) -> String {
                index < cells.count ? cells[index] : ""
            }
            // 消息 4 列：名称/内容/角色/时间；通知 3 列：标题/发布人/时间（extra 留空）
            if columnCount >= 4 {
                rows.append((title: title, summary: cell(1), extra: cell(2), date: cell(3)))
            } else {
                rows.append((title: title, summary: cell(1), extra: "", date: cell(2)))
            }
        }
        return rows
    }

    /// 去掉 HTML 标签、解码常见实体、把连续空白压成一个空格。
    static func cleanHTMLText(_ raw: String) -> String {
        var text = raw.replacingOccurrences(
            of: #"(?is)<[^>]+>"#, with: " ", options: .regularExpression
        )
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'")
        ]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        // 数字实体 &#12345; / &#x4e2d;
        if let regex = try? NSRegularExpression(pattern: #"&#(x[0-9a-fA-F]+|\d+);"#) {
            let nsText = text as NSString
            var result = ""
            var lastEnd = 0
            for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
                result += nsText.substring(with: NSRange(location: lastEnd,
                                                         length: match.range.location - lastEnd))
                let code = nsText.substring(with: match.range(at: 1))
                let value = code.hasPrefix("x")
                    ? UInt32(code.dropFirst(), radix: 16)
                    : UInt32(code)
                if let value, let scalar = UnicodeScalar(value) {
                    result += String(Character(scalar))
                }
                lastEnd = match.range.location + match.range.length
            }
            result += nsText.substring(from: lastEnd)
            text = result
        }
        return text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// 取正则全部匹配的第一捕获组。
    static func captures(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
            .compactMap { match in
                match.numberOfRanges > 1
                    ? nsText.substring(with: match.range(at: 1))
                    : nil
            }
    }

    // MARK: - 我的（个人信息）

    /// 个人信息。入口页 /xsxxxggl/xsgrxxwh_cxXsgrxx.html?gnmkdm=N100801 已登录核实（2026-12-31）。
    ///
    /// 注意：入口页本身是 HTML 表单页，不是 JSON 接口（第一版 POST 入口页解析 JSON，
    /// 真机验证只能拿到学号占位）。正方真正的 JSON 接口是
    /// GET /xsxxxggl/xsxxwh_cxCkDgxsxx.html?gnmkdm=N100801，返回扁平字典，
    /// 字段如 xh/xm，学院/专业/班级在 zsjg_id（或 jg_id）/ zszyh_id（或 zyh_id）/ bh_id 里，
    /// 这些 *_id 字段装的是显示文本而不是数字代码（开源 zfn_api 同款解析）。
    /// JSON 拿不到时，再 GET 入口页解析 HTML 表单的「标签：值」兜底。
    func fetchProfile() async throws -> StudentProfile {
        // 第一路：JSON 接口
        if let profile = try? await fetchProfileJSON(), !profile.name.isEmpty {
            return profile
        }
        // 第二路：入口页 HTML 表单解析
        let html = try await getString(
            path: "xsxxxggl/xsgrxxwh_cxXsgrxx.html",
            query: ["gnmkdm": config.profileGnmkdm, "layout": "default"]
        )
        if Self.looksLikeLoginPage(html) {
            throw JWXTError.sessionExpired
        }
        return Self.parseProfileHTML(html)
    }

    private func fetchProfileJSON() async throws -> StudentProfile {
        let (data, _) = try await getRaw(
            path: "xsxxxggl/xsxxwh_cxCkDgxsxx.html",
            query: ["gnmkdm": config.profileGnmkdm]
        )
        let text = String(data: data, encoding: .utf8) ?? ""
        if Self.looksLikeLoginPage(text) {
            throw JWXTError.sessionExpired
        }
        let json = try Self.parseJSON(data)
        // 返回结构可能是顶层扁平字典，也可能包在 data 字段里，宽容处理
        let dict = (json["data"] as? [String: Any]) ?? json
        return StudentProfile(
            name: Self.string(dict, ["xm"]),
            studentID: Self.string(dict, ["xh"]),
            className: Self.string(dict, ["bjmc", "bh_id", "bj_id"]),
            majorName: Self.string(dict, ["zymc", "zszyh_id", "zyh_id", "zy_id"]),
            collegeName: Self.string(dict, ["jgmc", "zsjg_id", "jg_id", "xymc"]),
            grade: Self.string(dict, ["njdm_id", "njmc", "nj_id"])
        )
    }

    /// 解析个人信息页 HTML：正方表单是 label + p.form-control-static 的键值对，
    /// 标签形如「学号：」「姓名：」「班级名称：」「专业名称：」「学院名称：」「年级：」。
    /// 按标签关键词归类，值为空或为占位符时跳过。
    static func parseProfileHTML(_ html: String) -> StudentProfile {
        var profile = StudentProfile()
        // 抓所有「<label ...>标签</label> ... <p class="form-control-static">值</p>」配对
        let pattern = #"(?is)<label[^>]*>(.*?)</label>\s*(?:<div[^>]*>)?\s*<p[^>]*form-control-static[^>]*>(.*?)</p>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return profile
        }
        let nsHTML = html as NSString
        for match in regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)) {
            guard match.numberOfRanges == 3 else { continue }
            let label = cleanHTMLText(nsHTML.substring(with: match.range(at: 1)))
                .replacingOccurrences(of: "：", with: "")
                .replacingOccurrences(of: ":", with: "")
                .trimmingCharacters(in: .whitespaces)
            let value = cleanHTMLText(nsHTML.substring(with: match.range(at: 2)))
            guard !value.isEmpty, value != "—", value != "-" else { continue }
            switch label {
            case let l where l.contains("姓名"):
                if profile.name.isEmpty { profile.name = value }
            case let l where l.contains("学号"):
                if profile.studentID.isEmpty { profile.studentID = value }
            case let l where l.contains("班级"):
                if profile.className.isEmpty { profile.className = value }
            case let l where l.contains("专业"):
                if profile.majorName.isEmpty { profile.majorName = value }
            case let l where l.contains("学院") || l.contains("系部") || l.contains("教学单位"):
                if profile.collegeName.isEmpty { profile.collegeName = value }
            case let l where l.contains("年级"):
                if profile.grade.isEmpty { profile.grade = value }
            default:
                break
            }
        }
        return profile
    }

    // MARK: - 基础请求

    private func makeURL(path: String, query: [String: String] = [:]) -> URL {
        var url = config.baseURL.appendingPathComponent(path)
        if !query.isEmpty,
           var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = query
                .sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
            if let withQuery = components.url {
                url = withQuery
            }
        }
        return url
    }

    /// GET 并返回原始数据（个人信息 JSON 接口用，带 AJAX 请求头）。
    private func getRaw(path: String, query: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: makeURL(path: path, query: query))
        request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        return try await perform(request)
    }

    private func getString(path: String, query: [String: String] = [:]) async throws -> String {
        var request = URLRequest(url: makeURL(path: path, query: query))
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        let (data, _) = try await perform(request)
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func getJSON(path: String) async throws -> [String: Any] {
        var request = URLRequest(url: makeURL(path: path))
        request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        let (data, _) = try await perform(request)
        return try Self.parseJSON(data)
    }

    /// POST 表单，返回响应文本和重定向后的最终 URL（登录判断成败要用）。
    private func postForm(path: String, fields: [(String, String)]) async throws -> (String, URL?) {
        var request = URLRequest(url: makeURL(path: path))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(config.baseURL.absoluteString + "/xtgl/login_slogin.html", forHTTPHeaderField: "Referer")
        request.httpBody = Self.formEncode(fields).data(using: .utf8)
        let (data, response) = try await perform(request)
        return (String(data: data, encoding: .utf8) ?? "", response.url)
    }

    /// POST 表单并解析 JSON。返回 HTML 登录页时判定为会话过期。
    private func postJSON(path: String, query: [String: String], fields: [(String, String)]) async throws -> [String: Any] {
        let (data, _) = try await postRaw(path: path, query: query, fields: fields)
        return try Self.parseJSON(data)
    }

    /// POST 表单，返回原始响应数据（消息/通知接口要按 JSON 或 HTML 双路解析时用）。
    /// 返回 HTML 登录页时判定为会话过期。
    private func postRaw(path: String, query: [String: String], fields: [(String, String)]) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: makeURL(path: path, query: query))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.httpBody = Self.formEncode(fields).data(using: .utf8)
        let (data, response) = try await perform(request)

        let text = String(data: data, encoding: .utf8) ?? ""
        if Self.looksLikeLoginPage(text) || (response.url?.path.contains("login_slogin") ?? false) {
            throw JWXTError.sessionExpired
        }
        return (data, response)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw JWXTError.badResponse("服务器响应异常")
            }
            return (data, httpResponse)
        } catch let error as JWXTError {
            throw error
        } catch {
            throw JWXTError.network(error.localizedDescription)
        }
    }

    // MARK: - 解析工具（宽容解析：字段缺失或类型不符时返回空，不崩溃）

    static func parseJSON(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw JWXTError.badResponse("服务器返回的数据不是预期的 JSON，接口可能需要核实")
        }
        return dict
    }

    static func dictArray(_ value: Any?) -> [[String: Any]] {
        (value as? [[String: Any]]) ?? []
    }

    /// 按候选键名顺序取字符串值，数字也转成字符串。
    static func string(_ dict: [String: Any], _ keys: [String]) -> String {
        for key in keys {
            if let value = dict[key] as? String, !value.isEmpty {
                return value
            }
            if let value = dict[key] as? NSNumber {
                return value.stringValue
            }
        }
        return ""
    }

    /// 从登录页 HTML 里解析 <input name="csrftoken" value="...">（属性顺序不固定，两种都试）。
    static func parseCSRFToken(from html: String) -> String? {
        let patterns = [
            #"name="csrftoken"[^>]*value="([^"]+)""#,
            #"value="([^"]+)"[^>]*name="csrftoken""#
        ]
        for pattern in patterns {
            if let value = firstCapture(pattern: pattern, in: html) {
                return value
            }
        }
        return nil
    }

    /// 解析登录失败提示（正方常见为 id="tips" 的元素文本）。
    static func parseLoginTip(from html: String) -> String? {
        guard let raw = firstCapture(pattern: #"id="tips"[^>]*>([^<]*)<"#, in: html) else {
            return nil
        }
        let tip = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return tip.isEmpty ? nil : tip
    }

    /// 判断返回内容是不是登录页（会话过期时教务系统通常直接返回登录页 HTML）。
    static func looksLikeLoginPage(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("<") else { return false }
        return trimmed.contains("csrftoken") || trimmed.contains("login_slogin")
    }

    private static func firstCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let captureRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[captureRange])
    }

    /// application/x-www-form-urlencoded 编码，保留重复键（如登录表单的两个 mm）。
    static func formEncode(_ fields: [(String, String)]) -> String {
        fields.map { key, value in
            "\(percentEncode(key))=\(percentEncode(value))"
        }.joined(separator: "&")
    }

    private static func percentEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

extension JWXTError: Equatable {
    static func == (lhs: JWXTError, rhs: JWXTError) -> Bool {
        switch (lhs, rhs) {
        case (.sessionExpired, .sessionExpired), (.captchaRequired, .captchaRequired):
            return true
        case (.loginFailed(let a), .loginFailed(let b)),
             (.badResponse(let a), .badResponse(let b)),
             (.network(let a), .network(let b)):
            return a == b
        default:
            return false
        }
    }
}
