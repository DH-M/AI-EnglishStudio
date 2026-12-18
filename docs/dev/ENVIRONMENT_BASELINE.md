# ENG-P0-01 开发环境基线

| 项目 | 状态 |
|---|---|
| Windows 开发机 | Windows 11 22H2，build 22621 |
| 开发工具 | Git 2.56.0.windows.4，Node 24.24.0，Codex 可用；本机没有可用的 Xcode/iOS Simulator/Swift 命令 |
| 本地 SQLite 旁证 | 已有项目便携 CPython 3.14.11 / SQLite 3.50.4；不是 GRDB 或 iOS 的验收环境 |
| GitHub | DH-M/AI-EnglishStudio；登录态仓库页面确认 Private；开始时空仓库 |
| macOS Runner | P0 计划标准 macos-15、Xcode 16.4、iOS 18.5 模拟器；配额与实际可运行性须以仓库 Actions 为准 |
| iPhone 与 iOS | 本人确认 iPhone 12 / iOS 27.2 用于测试，iPhone 17 是主力机。iPhone 16 仅是 CI 模拟器设备名 |
| Apple Developer Program | 本人确认尚未加入付费计划；P0 模拟器无需签名，真机拟用可配对的 Mac 上的 Xcode Personal Team，Mac 可用性待确认；官方 Xcode 27.2 需要 macOS Tahoe 26.6 或更新版本 |
| AI API | DeepSeek / 通义账户是否可用未知；P0 不请求 API Key，不调用模型 |
| Bundle ID | Spike 使用 `com.dhm.englishstudio.spike`；生产候选 `com.dhm.aienglishstudio`，签名前核验可用性 |

项目只使用指定的独立工作区。依赖由 CI 解析，不在 Windows 全局安装 Swift、设置系统 PATH，或借用其他项目的 API 凭据。
