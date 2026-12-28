# 阶段与门槛

工程阶段统一写作 ENG-P0…ENG-P11。它与 PRD 功能优先级 P0–P2、学习掌握等级 M0–M6 不同；工程里程碑称「发布里程碑」。

| 阶段 | 范围与验收 |
|---|---|
| ENG-P0 | 第一轮仅 P0-01 环境、P0-02 macOS/Xcode 原生最小工程和单测、P0-03 SQLite/GRDB 真读写迁移。P0-04 真机音频和 P0-05 四份决策齐备才结束整阶段。 |
| ENG-P1 | 正式 SwiftUI 工程和可持续 CI；依赖注入、配置隔离、无签名 PR 编译，签名另行手动验证。 |
| ENG-P2 | 领域模型和 Repository；SQLite 迁移、文件元数据、并发、失败回滚及数据重开保持。 |
| ENG-P3 | 课程资源包、校验、版本绑定、离线加载与 My Room；资源清单与每个引用、实际音频一一对应。 |
| ENG-P4 | SwiftUI 页面及 My Room 的离线听→选→反馈→保存闭环；预制音频可独立验收，系统语音能力留待 P5。 |
| ENG-P5 | 播放、录音保存/回放和识别降级。识别拒绝、断网、不可用都保留原录音，不宣称所有设备支持离线识别。完成 My Room 跟读、无提示表达和重启复习。 |
| ENG-P6 | 自由表达、原始记录和个人语料库。AI 输出不覆盖原始内容。 |
| ENG-P7 | 统一 AI 接口、错误处理、隐私与预算。V1.0 必须至少一家具备真实接入证据，第二家后置，与 PRD 和实施阶段主表一致。 |
| ENG-P8 | 本地学习事件、掌握程度、复习队列和档案。 |
| ENG-P9 | 首批内容、离线和可访问性；先评估 My Room 学习迁移，再扩其他主题。 |
| ENG-P10 | 备份恢复、数据控制、真机和故障验证，形成 V1.0 候选版。 |
| ENG-P11 | 第二个 AI Provider 等后续增强。 |

每阶段有开发、测试和独立复审记录，列出文件、设计、命令与结果、待验证项、真机范围、Schema 和依赖变化。验收后做对应 Git 提交；用于触发 CI 的技术验证提交不可冒充阶段通过。私有仓库、不强推、不自动签名发布。

2026-12-20：P0 已按用户真机反馈收尾，保留未确认项到 P1 实机清单。根据设计 06 §5，只推进 ENG-P1 / P1-OSS-00…05，交付候选 IPA 后暂停，正式进入 P2 需用户验收。

P1 历史候选和测试记录见 [P1 验收记录](P1-RESULTS.md)。

2026-12-20 13:01（UTC+8），用户明确反馈 P1 真机验证通过，授权进入 P2。未提供逐项测试记录；不推断每种权限、转写结果、签名细节或 iPhone 17 兼容性。

**历史阶段：ENG-P2，本地优先的领域模型、GRDB 数据层与音频关联。交付后停在 P2，等真机反馈，不自动开 P3。**

本轮 P2 已完成自动化验收并交付候选版本 0.1 (3)，[结果与包散列](P2-RESULTS.md) · [iPhone 12 清单](P2-DEVICE.md)。**停在 P2，真机待用户验证；P3 未开始。**

0.1 (4) 交付时：P2 已收到用户部分实机反馈；[录音关联副本专项收尾](P2-CLOSEOUT.md)仍待确认。**当时 P2 待最终实机反馈。**

2026-12-20 14:57（UTC+8）：用户确认 P2 关联录音副本可播放，最后一项验收通过。**当前阶段 ENG-P3：0.1 (5) 离线课程候选的开发、自动化与复审已完成并交付，已暂停。P4 须等用户真机验收。** [原生结果与 IPA](P3-RESULTS.md) · [iPhone 12 清单](P3-DEVICE.md)

2026-12-20：按专项纠偏要求在 P3 与 P4 之间插入 **ENG-P3.1 设计对齐**。P3 的 0.1 (5) 候选和分支保持不动；没有新增的 P3 真机通过结论。P3.1 检查见 [设计对齐](DESIGN_ALIGNMENT.md)，候选测试见 [真机清单](P3.1-DEVICE.md)。须 P3.1 真机验收并讨论、确认交互方案后，才能进入 P4。

## 最新阶段：ENG-P4.1 · 原生 My Room

2026-12-21：用户确认 ENG-P4.0 交互原型通过，认可视觉与引导式教学。依据 [07B 校对与阶段边界](P4.1-07B-RECONCILIATION.md)，P4.1 仅开发原生 Today、Explore、My Room 欢迎/认物/自由探索与本机位置恢复。正式的指令考查、整段会话和新录音收音不提前实现。P4.1 候选交付后等待用户 iPhone 验收，不自动进入 P4.2。

**ENG-P4.1 0.1 (7) 候选已完成 CI 和独立代码/视觉重审，等待用户 iPhone 真机验收。** [下载与验证记录](P4.1-RESULTS.md) · [真机清单](P4.1-DEVICE.md)。未进入 P4.2。

## 最新阶段：ENG-P4.2.0 · 听力交互原型

2026-12-21：用户确认 P4.1 已在 iPhone 12 整体验收通过。07C 原件与设计档案逐字节一致，不覆盖历史。新分支只验证 S04a、S05 的原生操作与离线恢复，奖励使用隔离测试数据，绝不写正式学习档案。[设计审查](P4.2.0-DESIGN.md) · [可行性评估](P4.2.0-FEASIBILITY.md)。交付后等待用户体验和讨论，不自动进入 P4.2.1。

**ENG-P4.2.0 原型已完成 CI 和独立代码/视觉重审。** [原型安装包与验证记录](P4.2.0-RESULTS.md) · [设备体验清单](P4.2.0-DEVICE.md)。等待用户体验与讨论确认，不进入 P4.2.1。

## 当前阶段：ENG-P4.2.1–P4.2.5 · 完整听力教学集成

2026-12-22：用户授权在独立分支 `codex/p42-listening-integration` 从 R2 基线 `747d677383b07b5cdc1e9ed4645d17b1076d11a0` 连续实现 .1 正式听辨、.2 场景操作、.3 词卡精听与回顾、.4 可关闭的成长、.5 回归和候选交付。仅本集成分支解除“先单独验收 R2 再开始 .1”的限制；原分支和原型数据隔离，旧通过记录不递延给 R2 或集成版。

保留 Today、Explore、欢迎与旧引导、正式旧课程和录音；增量迁移只验证独立历史夹具，不访问个人真实数据。允许正式离线课程与持久化，不新增麦克风采集、识别、口语评分、AI、个人语料或自适应复习。Windows 本地检查与原生结果分开记录。

交付门槛：Windows 离线体验、数据迁移与保全、分项复审、macOS 原生具名测试、原生截图、与验证提交一致的未签名 IPA 及 iPhone 12 清单。当前 R2 未进行新 macOS 构建（Actions 免费计算额度耗尽），未真机验收；集成开发不等待构建额度，免费额度内再执行关键原生验证。不得付费扩容、合并默认分支、签名或发布。阶段止于集成包交付与真机反馈整改；P4.3 须另行授权。

## 2026-12-23 — P4.2 V2.0 and 07G execution authorization

The user explicitly authorized V2.0 and 07G; the older accelerated brief is superseded only where inconsistent. Continue the existing integration branch, baseline `1a19d982d7a9cfdaa3bd59800d87d92719daaeba`. R2 remains isolated and not device-accepted. Do not merge the default branch.

- [ ] P4.2.1: independent listening entry, six word-only prompts (Sam), stable four core and sixteen extension tasks; guide/new/recovered users without early answer leakage.
- [ ] P4.2.2: valid object interactions, feedback end + 0.8s + one automatic transition, explicit pause/help/interruption recovery, guided composite action and legal seeded random rounds; preserve actual room layout.
- [ ] P4.2.3: six Kristin word cards, local translations, independent chunks, linked practice, per-profile cross-day queue and factual summary with active practice duration.
- [ ] P4.2.4: existing optional XP/targets/badges and historical data; new modes never expand core 4 or exceed 20 XP/day; append-only migrations only as needed.
- [ ] P4.2.5: Windows offline v2, content/license review, independent engineering and teaching reviews, 07G T01–T16 and V2.0 V01–V14, legacy R1/R2 coverage, exact reviewed SHA macOS build and named tests; then one unsigned ARM64 iPhoneOS IPA and iPhone 12 checklist. Real device and professional listening remain distinct gates.

Conditional: natural variants, fading prompts, next to only if validated; disclose omissions. No P4.3 implementation, cloud AI, new speech capture, actual user DB access, signing, paid construction or publishing. Mac free quota remains an external condition to verify before dispatch. [Acceptance matrix](P4.2-V20-ACCEPTANCE.md).

**2026-12-23 V2.0 代码收尾：** 上述 .1–.4 授权功能代码已落地，.5 Windows 回归、离线交付与独立源审已完成。代码候选 `9c61342f447b76dea592c63acdc67b07db9aea82`；59/59 工程、24/24 浏览器/模型、108/108 白名单、75 音频技术解码、两组生产 SQL 合成验证通过。原生 100/51 项与 12 张截图、Release iPhoneOS、未签名 IPA、用户真机仍待验证，因此上述验收复选框保持未完成直到相应门禁通过。免费额度恢复后续跑，P4.3 不自动开始。详见 [V2 结果](P4.2-INTEGRATION-RESULTS.md)。

## 2026-12-23 — 07H 听说整合布局续执行（仍为 P4.2）

用户新增授权 07H A–F，以先前交付记录 `dc2940e19a5c7860f3b2f6117853aa8996b2f9cf` 为基线。已核对指定 Windows 听说整合版 SHA `86c08565e209754c8f3d0bbb663ad800f75c118f6be160c7f79280fb7dfe882e` 及首页参考图；两者仅用于视觉和行为对照，不嵌入或覆盖。原 R2 隔离。旧 V2 的 Sam 独立词提示约定被新授予的 Kristin 统一独立词规则取代；历史 V2 播放事实按旧版本保持。阶段未进入口语实施。

- A：保留 4 核心、16 扩展、6 独立听词、6 卡、19 词块、3 落点；记录版本兼容和旧基线。
- B/E：单一 My Room 原生模式页，正式仅听力和探索两卡；四卡合成预览；Today/Explore 与旧入口、听力菜单、快捷/记录入口、源导航和确定性恢复；不接入口语。
- C：正式六词全部 Kristin，保留原 Sam 语料元数据及旧版本回执的可解释性，短语/反馈 Sam；音频时长与听感分列。
- D：保留连续反馈后 0.8 秒、暂停/后台/弹层、无重复结算，原题布局与关联练习、待练、原数据安全。
- F：H01–H12 加既有 V2/07G 门禁，独立工程和教学复审；免费额度确证后同一 SHA 原生测试及未签名 IPA，用户真机验收。参见 [07H 验收](P4.2-07H-ACCEPTANCE.md)。

**07H 收尾（2026-12-23）：** 源码候选 `5ac84539d5883c14d8fee87821d35f5260cf7bca` 已推送，Windows 70/70、课程 29/29、109/109 Git 资产、历史 V2 24/24 及三组 SQLite 合成回归通过；69 在用音频 276 次速度实测。P4.2 全量原生 113/52 和 19 张真实截图、同 SHA Release iPhoneOS/未签名 IPA、iPhone 12 真机、人工听感仍待。原 Windows 听说整合版和 R2 不改。1 月 2 日复查免费额度；P4.3/P5 等另行授权。详见 [07H 实施结果](P4.2-07H-RESULTS.md)。

## 2026-12-23 — 07H 第三轮独立 Review 整改（仍在 P4.2）

用户以 `4df1eb5105e7b66452a3938977b22e1a3733b2b3` 为审查基线，明确授权本轮四项源码核实、窄修、回归与两类独立复审：P1 跨自由探索/关联练习返回旧小结的正式 revision 与原小结保留；P2 仅对实际输出设备变化停双路声音/循环、取消自动推进；P2 随机查询的页面、会话和版本闸；P3 待练弹层明确首页与关闭，沿用安全停播/保存路径。阶段仍只在 07H，不改 Windows 成品、Kristin/Sam 分工、旧数据架构和原 R2；本次不启动 macOS Actions、签名、打包、发布或真机部署。[第三轮验收与复审](P4.2-07H-R3-REVIEW.md)。

**R3 整改结果：** 四项源码问题与复审交界已整改，代码 `6e3de435be31f780b395681d9d9c5079c1e51b5d`，74/74 工程、109/109资产、29/29课程、三组生产SQL合成回归与冻结历史24/24通过。下一原生门禁为128 iOS、52 SwiftPM及19图，全部待实际执行。本次暂不触发、打包或签名。详见 [R3 报告](P4.2-07H-R3-REVIEW.md)。

## 07H 第四轮独立 Review 源码收尾（2026-12-23）

第四轮根因是入口旧 presentation 校验失败后只丢回调，缺少终态。已统一入口状态/点击 lease，废弃迟读可主动重试/首页，已接受切换保存等待并只读核对最新版本，禁止过期查询/确认/未被接受的关联写入、重复执行或自动播放。独立复审核实并修复后台迟读、旧示范挂载、原小结保存失败重试、待练确认、词卡滑动关闭等同类边界；最终定向复审通过。源码候选 `75e43e51aab598a0f3f7f4b8c75ea4119e059ea1`；Windows 75/75 工程、29/29 课程、109/109 资源、三组 SQLite 合成检查、冻结历史 V2 24/24 通过。H01–H12 与 R4-01–R4-08 保留，新增17项原生测试（总145 iOS、52 GRDB、19图），均未 macOS 执行。无 IPA、签名、部署或真机验收；原 Windows v1.0、Kristin/Sam 及 R2 未改。按最新授权暂停新增开发，仅待明确恢复授权和免费额度确认后开始原生验证。详情见 [第四轮复审报告](P4.2-07H-R4-REVIEW.md)。

## 2026-12-24 — GitHub Actions 三模式构建工程优化

仅配置、脚本和文档，本轮不运行 Actions、IPA、不改产品。现改为 `quick`、`full`、`candidate` 三个 manual dispatch 模式，owner DH-M 明确确认相同 SHA 与已核对免费额度（不自动付费），仅 fresh attempt；旧 P4.2 push/PR 和构建标记退役。B 完整保留 145 iOS/52 GRDB/19图、跨进程及 Release Bundle，凭据来自官方成功 run/attempt+digest-bound artifact；C 必须同 SHA B，Linux 前置不通过不开 Mac。Windows 89/89、109资产、24/24冻结历史、三组SQL、actionlint、两轮独立复审及闭环复核通过，未实际运行原生。源码 `90e9d3718b3468c395ab3c333bad912ed8af2064`，详见 [三模式使用说明](P4.2-BUILD-MODES.md)。默认分支历史 P0 无正式工作流，预制仅本地单文件登记提交 `59b683df44606194aeaff43f002cab7e88fde96c`（未推送默认分支，禁止合并产品）；等待用户授权登记及首次真实验证，已复查免费额度后才开始。不进入 P4.3/P5。

## 2026-12-24 — Public/Private 双状态授权（本次以 Public 首次原生验收）

用户正式授权仅在公开风险审查通过后对指定仓库 Public 切换、工作流单文件注册和 Quick/Full/Candidate 原生验证。三模式已固定仓库名称及 immutable ID 1501670139，同时接受明确 private/public；禁止 internal、缺少/矛盾 visibility、fork/PR、冒用 repo ID、错误 owner/ref/SHA 或重跑。正式 Linux preflight 和 Mac 开始用官方 API 核对当前 visibility 与 dispatch 一致；Mode B schema 2 凭据含仓库 ID、visibility，Mode C 要求同 SHA、同 visibility、官方 run/attempt/所有门禁及准确标准 runner labels（ubuntu-24.04、macos-15），不得跨可见性沿用旧 B。切换 visibility 后如需打包应先新 B。历史 branch 仍 Private-only；默认 P0 仅登记 workflow 文件，不合并 P4.2 产品代码。

当前功能基线不变，Windows 工程 94 项、109 资产、三组 SQL 和 P4.0 音频/交付回归通过，原生 145/52/19 待实际运行。公开前审查另存用户交付目录，不将敏感检查细节或文件发到公开仓库。来源许可确认、原数据及现有资源保留，不新增 P4.3/P5，不签名、不部署、不创建公开 Release。

### P4.2 Public native build capacity contingency (2026-12-24)
Public transition completed after audit. Initial ARM Quick succeeded; Full had no runner allocation, no native tests. Explicit standard Intel fallback preserves all native gates and same-SHA evidence; A/B/C must be repeated before candidate delivery. No P4.3/P5, signing, deployment or real-device acceptance.

Intel Full 51500351080 timed out in test 122 (52/52 host and 121 iOS cases passed in logs, no assertion failures recorded). Increase Intel-only finite CI budgets; all exact gates and tests retained. No Full proof or IPA yet.

Native 51515215130 host 52/52 and hosted XCTest 114/114; UI runner failed at AX initialization. Add CI-only simulator readiness and a single exact-error fresh complete suite retry; original full gate remains mandatory.

Full 51522473927 complete native execution 142/145, 52/52 host; actual UI issues isolated, targeted correction and exact full rerun required. No IPA.

### P4.2 pre-acceptance (2026-12-24)

One-time verified unsigned arm64 iPhoneOS trial IPA 0.1 (10) delivered, not formal Mode C. Formal Full failed/timeout, 135/145 iOS and 52/52 host; fix verified AX-query bottlenecks without changing gates. Remaining: full named tests, 19 screenshots/standalone restart, Release and Mode C proof, separate iPhone acceptance. No P4.3/P5. See [build evidence](P4.2-BUILD-MODES.md).

Full 51616516844 completed 145 iOS/52 host/19 screenshot/cold restart/Release, but formal B record publication failed at integer row ID schema mismatch. Strict producer/consumer type correction only; repeat exact-SHA A/B/C; pre-acceptance remains separate.

### 2026-12-26 真实课程、AI 助手及知识库统一体验线
仅在已授权的独立真实课程分支接线；不修改 P4.2 正式工作树、启动 07F 正式开发或自动推送。真实课程入口、精确教学上下文和录音互斥、Keychain、GRDB v6、分类验收及回退要求见[统一任务及当前门禁](COURSE-AI-INTEGRATION.md)。之后按 Windows 证据、独立复审、同 SHA 原生验证、IPA、用户真机分别记录。

### P4.2 真机反馈整改（2026-12-25）

在 `18c631352ff675f8ed8db061ddcb442b19478091` 上调整练习结果和自由探索词卡。原听力内容、课程身份、评分与奖励继续使用 07H 规则。当前停在 P4.2 真机复验阶段。后续按 07F 进入 P4.3 情景口语，须先由用户验收 P4.2 并明确启动。新增听力内容另行安排。[本轮整改与复验记录](P4.2-DEVICE-FEEDBACK.md)

## 当前阶段 12 · 前台连续语音与课程全局助手
以已交付的 R4 0.1(11) 为基线，在同一宿主推进 0.1(12)：先完成自动轮流式，再单独评估自然插话；不启动 07F。窗口一单写公共宿主、课程/引用/音频协调与集成，窗口二单写包内语音、轮次与设备适配。代码及 Windows 证据不代表模拟器/真机通过。新 SHA 按原免费 Full → 同 SHA Candidate 的实证链交付，当前门禁和待验项目见 [12 执行记录](PHASE12-ASSISTANT.md)。

## 12 阶段：本地 → 原生专项 → 按需体验包 → 收尾 Full
当前 R3 在 33678ca 的两个 UI 整改基础上准备固定三用例入口；本地门禁和静态检查不证明设备运行。第一步只确认并执行 focused，完整保留 258 项 iOS / 59 项 host / 27 图的最终回归。专项实证通过后才询问是否同 SHA 体验包或 Full；未经选择两者均不运行，已有同提交有效验证不重复。[流程与未验清单](PHASE12-FOCUSED.md)。


## 第15轮 · 离线情景口语与自由口语
最新授权仅在功能分支 codex/p43-offline-speaking 对真实 My Room 接入两种口语。沿用第14轮 a56664c 原有签名身份和课程数据；三幕/六主题、自愿录音、按显式意图回应、有停音回执才入页。运行最新功能分支真实具名专项，回归旧具名库存，不将历史证据或模拟器当作本轮真机验收。精确版本、矩阵、缺陷复测、未验证项与最终实物见15D交付记录。
