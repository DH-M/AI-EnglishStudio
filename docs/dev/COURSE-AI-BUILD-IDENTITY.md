# 真实课程宿主、历史 R3 和本轮交付身份

## 已复查：旧合成 R3 的离线证据（不是新课程包的验收）

依据已留存的跑次/API 元数据、官方 ZIP、设备构建日志、Manifest、发布的 IPA 和历史安装反馈。未连接手机、未签名安装、未读取用户数据库、签名凭证或 Key，未重新触发 R3。

|链环|本地可复核结论|
|---|---|
|跑次/工作流|51860692804 / attempt 1；.github/workflows/ab11-package-r3-once.yml；验证包装源码 0956ceb8b1cdbbe6f73dfa23afe92086bb120799，被检合成源码 7ddb20f407831505d54e2ff8f304a3dabe0d6601。|
|工程/入口|设备构建日志的 xcodebuild 参数为 StudioCombinationLab.xcodeproj -scheme StudioCombinationLab。历史 62 个具名通过只属合成目标。|
|官方下载件|unsigned artifact ID 17878118109，外层 ZIP SHA-256 ac4f9cbb5d14258437e48e891abc1e587e817ac502d523461c4fc51b98603439；evidence artifact ID 17877893799，外层 SHA-256 a6b42565cd4dd5727d06fa345c9d8a2c322ac90845b089902ca1a340622cdc60。后者含设备构建日志、设置、树清单、源回执、测试与 manifest。|
|交付文件|设计文档目录 11AB-B-合成预集成真机体验交付/R3-51860692804/StudioCombinationLab-unsigned.ipa，与外层下载 ZIP 中的 IPA 逐字节相同（642124 B），SHA-256 014714f52dd8b77ce6d3fbb31ed134d5c8197cf4873db84dcfa83fa4928fd885。|
|IPA 内部|只有 Info.plist、PkgInfo、StudioCombinationLab 可执行文件。可执行 SHA-256 666397a3267ce444688be38aefd4ab80822da134b6a26e17a2cd3a19434c12c9。Bundle ID com.dhm.aienglishstudio.synthetic.combination、显示名“离线组合检验”、0.1 (1)。无正式课程资产。|
|同名及签装|本次核查的设计目录只发现一个该名称的 R3 IPA，另有不同的 P4.2/PRE/AI02 包。曾出现免费签名 App 数量已满 0xe8008021；不能等同于后来某次成功安装。之后实际送签输入/签后 App/手机启动身份未形成闭环。|
|手机观察|用户看到“分段听 / Find the chair.”；此观察不能替代可执行文件或签后 Bundle ID 证据。不能据此认定用户打开错 App，也不能把身份不符报告当成通过。|

## 统一版的正证据

- 正式分支 codex/integration-course-ai；EnglishStudioSpikeApp（SwiftUI @main）→ EnglishStudioSpike 工程/Scheme/可执行文件，保留 com.dhm.aienglishstudio.spike，不能借换 Bundle ID 跳过升级路径。
- 版本 0.1 (11)，宿主标记 course-ai；在 App 的探索→设置中核对版本/宿主/短码。B 用 UI test bundle 独立注入的源码 HEAD 校对显示；Release 读实际 .app；C 再打开 .ipa 校验 Info、Mach-O/资源/未签名、完整源码和可执行散列。不能根据文件名或界面字符串单独断言。
- 正式 App 只纳入课程允许资源；拒绝第二个 App、测试 bundle、未允许的文件/目录、证书和 profile 等。历史 fixture 仅属测试目标。
- B 为 full（不是 quick），C 为 candidate，须同一分支同一完整 SHA 的 B 真实成功，从 GitHub 官方 API 校验 Run/Attempt、workflow、owner、SHA、实际步骤、artifact ID/digest、具名 XCTest/截图和设备构建回执。B 与 C 各记录实际 Mach-O 哈希，跨构建可能有非确定性 UUID；C 中 IPA 必须匹配 C 自身 .app。旧 P4.2、R3、AI02 均不能用于本轮。
- 授权限 Public、标准免费 macos-15-intel；workflow_dispatch，confirm_free_quota=true、expected_sha=<冻结40位SHA>、mac_runner=macos-15-intel；B 不填 verification_run_id，C 填新 B 官方 run ID。普通向该新分支推送不启动三模式或旧 p31/p41；使用已登记路径 .github/workflows/p42-ios.yml，无须改旧分支或默认分支。本地工作未触发 B/C。候选文件 AI-English-Studio-Course-AI-unsigned.ipa。
- 需要手机核对时，只核对交付 SHA-256、送签输入、签后 Bundle ID/版本和 App 内短码；不索取 Apple ID 密码、证书、Key、数据库或隐私内容，不要求卸载现有正式 App。真机、VoiceOver 朗读、录音路由、真实 DeepSeek 单独记验收，模拟结果不替代。

## C 已正式生成并下载之后的离线复核

从官方 C run 的 API/下载元数据独立取得 artifact digest、B/C run ID；不要把 ZIP 自己宣称的 SHA 作为预期值。以冻结源码检出执行以下只读命令（不联网、不提取到用户数据目录）：

    python3 scripts/course_ai_identity.py delivery-audit --delivery <官方C下载.zip> --official-digest <官方外层64位SHA256> --sha <冻结源码40位SHA> --full-run <B-run-ID> --candidate-run <C-run-ID>

此检查逐项核验外层 ZIP、内部 IPA、manifest、.sha256 和实际构建身份，输出可供签前核对的 IPA/可执行哈希；自身不证明提供 digest 的人或渠道是 GitHub。未成功时暂停交付，不用旧包或 R3 替代。

## B 原生证据必须包含什么

以生产冻结点 282b629a70b78354c1aea04d4767ca129c3d9ab5 逐文件清点（不是执行结果）：App hosted 126、Shell UI 36、CourseAssistantKit 独立 77，共 239 个 iOS XCTest；另有 59 个 macOS host XCTest、24 张截图、109 个课程资源。清单及权限门禁的最终 commit SHA 在申请/交付时外置记录，避免把自引用 SHA 硬写进源码。

- iOS 模拟器：config/p1-required-xctests.json 与实际 .xcresult 的测试名称精确双向匹配；config/course-ai-ios-targets.json 另按 App hosted、Shell UI、独立 CourseAssistantKit 单元测试目标分别核对。原先 152 个 iOS 例被独立的 floor 名单保护。App hosted 真实课程组合用例是 CourseAIEndToEndTests/testRealCourseConsentMockTransportAndPersistentKnowledgeJourney；不访问真实 AI 服务。
- macOS SwiftPM 数据库：config/p2-required-host-tests.json 与真实日志逐名核对，原有 52 个不删。包括正式 GRDB 写入、独立 sqlite3 进程只读复开，从 v5 升级、拒绝陈旧写入与失败仍可学习。
- 截图：22 个历史视图加 CourseAI-BuildIdentityLarge、CourseAI-OfflineGuidance；必须从同一次模拟器 XCTest 取满24张并逐张复审，不把截屏当作手机实测。当前 App 导航对设置、AI 配置、课程入口、暂停和显式回原题作断言。
- 工程：在固定 Xcode 16.4 (16F6) / iOS SDK 18.5 下由 XcodeGen 实际生成工程并复查真实入口、成员、支持的平台与精确依赖，证明完整 Debug 模拟器与 Release iPhoneOS device 构建。原有全量重启、课程资源审核保留。只有原先严格匹配的模拟器 AX 启动故障允许一个窄化的本次进程重试；必须全部具名 App hosted 通过且 UI 和其他套件未启动，绝不因失败用例、跳过、缺件而重跑掩盖。
- Windows 只能实际执行 Python 工程、SQLite/子进程和工作流 lint 等；不能在 Windows 宣称执行过上述原生 XCTest、在装 App 的 VoiceOver 朗读、真网络或签装。C 不代替 B；纸面签装路径也不是手机验收。
