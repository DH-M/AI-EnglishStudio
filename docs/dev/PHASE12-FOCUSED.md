# 第 14 单 · R5 输入专项

本轮以 [整改与复审记录](R5-INPUT14.md) 和 scripts/phase12_focused.py 的 v2 固定清单为准。原生专项需要 26 项全通过、零跳过、12 张逐例绑定截图。旧收据不可用于体验包。先核实分支、新 SHA、所有者授权、公开标准 runner 和在途记录。专项成功并逐图复审后只询问“直接出体验 IPA”或“暂不出包”。本轮不运行 Full 或 Candidate。体验包仍需同 SHA 的 reviewed-focused 输入和官方三份摘要，fullVerified=false。

以下为 R5 历史操作记录，保留原参数来源和证据背景。

# 第 12 阶段 · 专项验证与体验包操作手册

**顺序：本地检查 → 精确原生专项 → 按需体验 IPA → 阶段收尾 Full。** 以下为实施方案，不是已通过的原生记录。不要用早期 R2（256/258）、旧 R4 Full 或 Windows 测试冒充本轮证明。

### 本次固定范围

基于 UI 修复 `33678ca59911e777a74039db1c69c1e846256262`；真正推送和验证的是包含本操作入口的新冻结提交。保留一个真实 App-host 冷启动用例和两条曾失败的真实 UI 流程：

| 测试目标 / 类 / 方法 | 要验证什么 |
| --- | --- |
| EnglishStudioSpikeTests/LaunchProbeTests/testSpikeEntryLoadsInNativeAppHost | Xcode 启动测试宿主，核对真实 .app 和可执行身份、加载界面；不是 SwiftPM 或 mock 代替启动。 |
| EnglishStudioShellUITests/CourseAIJourneyUITests/testJadeDockThreeFormsKeepCourseNavigationReachable | 真实进入未配置的课程助手；球→紧凑→放大→收起→结束；三个真实按钮身份、可点区域≥44 pt；保持紧凑面板时切换真实课程 tab、更新位置且只存在一个入口。 |
| EnglishStudioShellUITests/P42PrototypeUITests/testListeningAssistanceAndTapPlacementPersistAcrossRelaunch | 实际听力/放置、恢复；设置目标、球与开关不重叠，点真实开关一次，值 1→0；真实关闭、摘要成长记录隐藏，终止并重启后保持。 |

固定 iPhone 12 / iOS 18.5 Simulator、Xcode 16.4 (16F6)，不可自定义测试过滤条件。保留已审定业务断言，专项不重试失败用例。三条用例按真实 XCTest Summary 和每个目标的 `nodeIdentifierURL` 精确核验：3 个唯一项、全部 Passed、无失败/预期失败/跳过，同一指定模拟器。两条 UI 也分别启动 App，旧场景包含真实终止/重开。预估 **20–35 分钟，不含排队**（依据现有工程的编译启动与 R2 第二条 UI 约 407 秒）；原生步骤上限 38 分钟，macOS 作业上限 55 分钟。仅固定的初次宿主启动签名连续停滞 6 分钟才提前失败，正常运行不受该守护限制。

### 确认与启动

1. 检查 worktree/branch/40 位 SHA、官方 repo `DH-M/AI-EnglishStudio`（Public、非 fork、ID 1501670139）、owner ID 62165304、标准免费 `macos-15-intel`、既有工作流 ID 462336863。确认精确 SHA 的现有运行、该分支的在途/排队任务和已有同提交证据。有在途则报告并等待，不取消、不再派发。已成功且仍可验证的同 SHA 专项收据直接复用。重复调度防线在 Linux 前置执行，同 SHA/mode 已在途或成功则拒绝 Mac 分配；已成功记录若过期/损坏，应先报告，不自动重跑。
2. 所有者确认具体方案之后，才可非强制快进推送正式集成分支（绝不改默认分支）。只在固定 `p42-ios.yml` 上做一次 `workflow_dispatch`：ref=`codex/integration-course-ai`，inputs=`{build_mode: focused, expected_sha: <冻结40位>, confirm_free_quota: true, mac_runner: macos-15-intel, verification_run_id: ""}`。确认远端分支返回相同 SHA、真实 run ID/attempt 1。HTTP 结果不确定先查官方运行，不再次盲派发。若 422/未识别该 ref 的选项，停止报告；**不退回 Quick、Full 或改默认分支**。
3. Linux 只查来源/锁/资源与去重；macOS 生成真实工程、校验依赖，执行固定三项。成功时保留 `course-ai-focused-evidence-<run>-1`，含 xcresult、动作层级/屏幕记录、日志、真实 iOS 用例树和按用例导出的六张具名 PNG：Course12-JadeOrb/Compact/Expanded 及 Focused-Reward-On/Off/AfterRelaunch。失败不签发成功收据；尽量在原始 xcresult 内保留 Xcode 失败截图/视频/操作，另导出可用的失败活动、摘要、用例树及标明是**失败后**的模拟器当前屏幕。即使早于第一帧失败、没有可用截图，也保留已有日志，不伪造截图、不把空结果当通过。
4. 独立复核官方作业/逐图/实际 SHA、3/3 及证据 digest；`course-ai-focused-receipt-<run>-1/focused.json` 明确 `fullVerified=false`，和正式 Full 的作业、名称、schema、支持证据互不替代。此时询问所有者“直接编译体验 IPA，还是继续 Full？” **此处暂停，两条路均不是自动后续操作。**

### 选项 A：同 SHA 体验 IPA，仅供本人设备体验

- 只接受所有者对同 SHA、专项已独立复审后的明确选择。手动 `build_mode=experience`、相同 ref/SHA/免费标准 Runner、`verification_run_id=reviewed-focused:<成功专项 run ID>`，其余输入同上。裸数字、Full 收据、其他 SHA、重跑 attempt、失效证据均不满足。Linux、Mac 和实际打包前分别复核 GitHub 官方 run/job/步骤/runner/actor 与 CRC/官方 SHA256 绑定的 scoped receipt 和证据元数据。不得去掉正式 Mode C 的 Full 依赖，也不得误称已全量通过。
- 生成真正的 Release iphoneos，复用锁定依赖、109 个课程资源逐字节审计、负面资源哨兵、原始准确 Bundle ID `com.dhm.aienglishstudio.spike`、0.1(12)、内嵌 source SHA、ARM64、iOS17+/SDK18.5、无签名/描述文件/私密数据、归档严格白名单、CRC/IPA SHA256。输出独立名 `AI-English-Studio-Course-AI-Experience-unsigned.ipa`、.sha256、`package.json`（artifactKind、formalCandidate=false、fullVerified=false、notVerified）及标注“体验包，非正式候选”的安装说明；这个包和旧 App **不是不同安装身份**。不得卸载、清库、换签名身份，CI 不签装、不发布、不执行真实服务请求。手动 `experience` 预计约 10–25 分钟、不含排队，Mac 作业上限 50 分钟，不再重复专项。
- 交付前，从官方 API 查验此次体验包 run/attempt、对应成功打包步骤、来源/标准 runner、三个官方 digest（体验 ZIP、专项收据、专项证据）。**不要从离线 ZIP 自己“证明”其云端来源**。依据已核实的官方值离线执行：
  `python scripts/phase12_experience_audit.py <下载ZIP> --sha <同SHA> --outer-digest <体验ZIP的64位SHA256> --focused-run <专项ID> --experience-run <打包ID> --receipt-digest <专项收据ZIP的64位SHA256> --evidence-digest <专项证据ZIP的64位SHA256>`。
- 未验证范围：其余 255 项 iOS 用例、59 项独立宿主 SwiftPM/GRDB、27 图全清单、跨进程 Full 门禁、剩余课程与语音全量回归；未做 iPhone 12 真机签装、系统权限/音频路由或付费服务实际问答。体验验证结果不能递推为阶段验收通过。两次真实语音问答/小球下跨页/明确退场等由机主显式发起，另行记录。

### 选项 B：阶段收尾 Full

只有所有者选择 Full 或阶段收尾时再跑原全套：258 项原生、59 项宿主、27 图、跨进程、Release/资源与后续逐图复审。正式 `candidate` **仍只接受**本 SHA 完整 Full 的官方验证记录；既有已核实同 SHA Full 不重跑。收尾 Full 必须独立运行它原有完整库存（其中的 3 个专项用例属于原完整库存，不拿早期“3 项通过”去替换或删去）。保留旧 Quick/Full/Candidate 工作流语义与时限。

验证分栏：Windows 检查｜静态/独立复审｜原生专项｜可选体验 IPA｜Full／正式 Candidate｜真机验收。任何一栏缺失，须如实记“未执行”“不通过”或“待用户验收”。

### 冷启动模拟器的系统迁移边界

R4 原生专项在模拟器系统迁移阶段达到 240 秒等待上限，未执行 XCTest。保留证据，不把失败后的主屏截图当作就绪或通过。只有专项模拟器引导使用以下规则：在同一设备上运行一次 `simctl bootstatus -b`。默认等 240 秒；仅当原始输出显示至少两个不同的系统迁移插件，且最近 90 秒有新插件或后续阶段推进时才继续等待。重复计时、同一插件心跳、进度回退和仅有截图均不能续时。绝对上限 420 秒；超时停止本次等待，不重启、不换设备、不重跑测试。原命令必须退出 0 才执行原生三例。原始引导日志 `focused-bootstatus.log` 随专项证据留存，之后的相同设备身份、3/3、六图及收据校验仍不可省略。38 分钟原生步骤及 55 分钟作业上限不变。
