# 南工助手

原生 Swift + SwiftUI 的个人教务 App，对接南昌工学院教务系统（正方教务 jwglxt）：
`https://jwxt.ncpu.edu.cn:8088/jwglxt`

四个页签：**课表 / 考试 / 消息 / 我的**，数据全部来自教务系统接口抓取。

## 设计与系统版本

- 部署目标 **iOS 26.0**：液态玻璃（Liquid Glass）`glassEffect`、玻璃按钮
  （`.buttonStyle(.glass)` / `.glassProminent`）、悬浮底栏
  （`.tabBarMinimizeBehavior(.onScrollDown)`）的最低版本，
  在 iOS 27 上为原生呈现。如需只支持 iOS 27，把工程里的
  `IPHONEOS_DEPLOYMENT_TARGET` 改为 `27.0` 即可（注意 GitHub Actions 的
  macOS runner 需带对应版本 Xcode）。
- Bundle ID：`com.example.JWXTApp`（自签安装时可改成自己的）。

## 安全约定

- 学号密码只发送给学校教务域名，密码发送前用服务器 RSA 公钥加密；
- 密码只存本机 Keychain，不写入普通文件；退出登录时删除。

## 接口说明（入口已登录核实，JSON 细节待真机验证）

2026-12-31 登录南昌工学院正方教务 V9.0 只读勘察核实：登录为学号+密码，
无验证码、无二次验证，登录后跳 `/xtgl/index_initMenu.html?jsdm=xs`（学生角色）。
四个功能的入口页与 gnmkdm 均已核实；但浏览器看不到网络请求明细，
JSON 数据接口的请求参数名与响应结构未抓包验证，课表 / 考试 / 个人信息的数据
接口路径仍是正方常见值，集中配置在 `JWXTClient.swift` 的 `JWXTConfig`。

| 功能 | 入口 URL（已核实） | gnmkdm | 数据接口与核实状态 |
| --- | --- | --- | --- |
| 登录 | `GET /xtgl/login_slogin.html` 解析 csrftoken；`GET /xtgl/login_getPublicKey.html` 取公钥；`POST /xtgl/login_slogin.html`（yhm/mm×2/csrftoken/language/ydType） | — | 登录方式已核实（无验证码）；表单字段为正方常见值，待真机验证 |
| 课表 | `/kbcx/xskbcx_cxXskbcxIndex.html?gnmkdm=N2151&layout=default` | N2151 ✅ | `POST /kbcx/xskbcx_cxXsgrkb.html`（xnm/xqm/kzlx=ck，解析 kbList）为正方常见值，JSON 结构待真机验证；学期下拉显示 1/2/3，「1」的 value=3 已核实 |
| 考试 | `/kwgl/kscx_cxXsksxxIndex.html?gnmkdm=N358105&layout=default` | N358105 ✅ | `POST` 同入口 `?doType=query`（解析 items）为正方常见值，JSON 结构待真机验证；页面表格含课程代码/名称、考试名称/时间/地点、座位号、准考证号、考试方式/类型、备注、校区、教室、课程类别、教师信息 |
| 消息 | `/xtgl/index_cxDbsy.html?flag=1`（「消息概览」，本角色/其他角色页签、待阅/已阅筛选；字段：消息名称/消息内容/对应角色/创建时间） | 无 | 入口已核实；JSON 未抓包，代码先 POST `doType=query`+queryModel 分页按 JSON 宽容解析，失败则 GET 入口页解析 HTML 表格兜底 |
| 通知 | `/xtgl/xwck_cxMoreXwList.html`（字段：新闻标题/发布人/发布时间，标题查询框+showCount 分页） | 无 | 入口已核实；解析方式同消息（JSON 优先、HTML 兜底）。消息页内以「消息 / 通知」两个分段分别加载 |
| 我的 | `/xsxxxggl/xsgrxxwh_cxXsgrxx.html?gnmkdm=N100801&layout=default`（基本信息/学籍信息/其他信息页签，含学院/专业/班级/年级/校区） | N100801 ✅ | `POST` 同路径为正方常见值，JSON 结构待真机验证 |

**默认学期**：不要直接用教务页面默认打开的学期——2026 年 12 月页面默认跳到
2026-2027 学年第 2 学期，那时课表为空；正确默认是第 1 学期（xnm=2026，xqm=3）。
App 按日期推算：9~12 月=当年学年第 1 学期，1 月=上一年学年第 1 学期末，
2~6 月=第 2 学期，7~8 月=第 3/短学期（无短学期课程时可手动切回第 2 学期）。
xqm 编码 3=第一学期已核实，12=第二学期、16=第三学期为正方常见值，待真机验证。

已知风险：

- **验证码**：已核实正常登录无验证码；多次失败后若弹出验证码，
  需在登录页加载验证码图片（正方常见 `/kaptcha`）——代码已预留 yzm 字段；
- **JSON 结构**：课表 kbList、考试 items、个人信息字段名均为正方常见值，
  若真机返回结构不同，改 `JWXTClient.swift` 对应解析即可；
- **RSA 细节**：modulus 格式、密码是否需反转等个别学校有差异，待真机验证。

## 用 GitHub Actions 打包 IPA

1. 把本项目推送到 GitHub 仓库（公开仓库打包免费；私有仓库有每月免费额度）。
2. 打开仓库 **Actions** → **Build unsigned IPA** → **Run workflow**。
3. 在运行记录的 **Artifacts** 下载未签名 IPA；推送 `v1.0.0` 标签会自动发到 Releases。
4. 未签名 IPA 需用 AltStore / SideStore / Sideloadly 以自己的 Apple ID 签名安装，
   免费账号签名 7 天过期。iOS 26/27 设备自签需先在设置里开启开发者模式。

## 项目结构

```
JWXTApp/
  JWXTAppApp.swift      入口，注入 AuthState
  ContentView.swift     登录页/四页签切换、悬浮底栏、通用状态视图
  LoginView.swift       登录页（玻璃卡片）
  ScheduleView.swift    课表（按星期分组、学期切换）
  ExamView.swift        考试列表
  MessagesView.swift    消息/通知双分段列表
  ProfileView.swift     我的（个人信息卡片、退出登录）
  Models.swift          数据模型与学期推算
  JWXTClient.swift      网络层：登录/课表/考试/消息/通知/个人信息、会话过期识别
  RSAEncryptor.swift    modulus/exponent 构造 RSA 公钥并 PKCS#1 v1.5 加密
  KeychainStore.swift   密码 Keychain 存取
  AuthState.swift       @Observable 登录状态、自动登录、退出登录
  Assets.xcassets/      图标与强调色（占位，需补真实图标图）
.github/workflows/build-ipa.yml  GitHub Actions 未签名打包
```
