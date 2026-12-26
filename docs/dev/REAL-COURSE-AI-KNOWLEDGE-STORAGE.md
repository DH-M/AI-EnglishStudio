# 真实课程统一体验：个人知识仓储与数据升级

本记录对应数据实现 `7b7e50c1cdf1a4c4096a91af44f4cf45dd5f2f50`、夹具与测试 `4beebd24ad19a81b3aa2d194c064329f837a6cdc`。源自已发布 P4.2 数据基线 `b95a536183413c8278079c682d65da24b73b71e7`。目标为真实课程的单一 App；本项不启动正式 07F、不修改旧探针或其数据，不使用真实用户库演练。

## 数据链路与失败语义

- 真实课程的 `StudioWorkspace` 缓存单一 `StudioDatabase`。集成负责人注册 `studio-v6-personal-knowledge`，课程专用 `init(fileURL:courseOnly:true)` 在 v5 即可运行；显式进入个人仓储才在**同一**句柄调用 `enablePersonalKnowledge()`。已有 v6 照常验证，不提前降级。全库身份、连续 GRDB 迁移历史、结构、quick_check、外键校验保留。
- 数据模块不依赖 AI。App 层 `CourseAIKnowledgeBacking(database:)` 实现 `AI08KnowledgeBacking`，注入生产 `AI08KnowledgeRepository`，没有文件路径、第二个连接池、实验临时库或“失败则空列表”回退。AI 关闭时，个人卡在底层数据库中仍可离线读/改/删。保存失败必须向界面显式反馈，不算已保存。
- 稳定本机课程所有者沿用原有 `local-owner`，不接受 UI/模型提供的 profile ID。每个新表的键、每次查询/写入/删除、全库回执和 CAS 的条件均包含 profile。保留其他合法 profile，测试可用同一 cardID/sessionID 隔离验证；当前没有新建多账号或切换产品功能。所有者仅在第一次实际提交时按既有机制生成（已存在绝不覆盖）。
- 追加式 v6 只创建 `personalAIHeads`、`personalAIReceipts`、`personalAICards`、两个索引和两个保护回执的触发器。无 ALTER/DROP/改写历史表，读取旧来源不依赖课程外键仍然存在。定义冲突会整个事务回滚。保留旧 v5 的课程兼容句柄，迁移冲突后不清库、不重开空库、不自动重试写入。
- 快照绑定本地句柄及 owner/generation。变更在现有 GRDB 串行写事务中比较 generation；新 receipt 与 0～3 张卡原子提交。个人编辑/删除只允许 1 张、预期旧 revision；不允许篡改来源/原文或创建时间。删除保留单次 session 收据，迟到的同次提炼不能复活卡片。不同来源版本或不同含义不按拼写合并。数据层拒绝非法形状或过期写入，不向调用者泄露 SQL、原文或机器路径。其他句柄已经处理同一 session 的边缘竞争由 AI 端核对收据；不重发模型请求。
- 值为本地可信来源字段与已确认的卡片内容，未存聊天、密钥、模型请求或模型指定的主键。重新安装旧版、卸载、清理用户库均不是回退方案。

## 证据分层

**Windows SQLite（本轮实际 8/8）：**运行 `python -B packages/LocalDataSpike/tools/verify_personal_knowledge.py`。它从**当前产品 Swift 源**读取真实 SQL 定义及插入/更新/删除/收据/CAS 语句，所有测试仅以全新临时目录和合成资料运行。覆盖：

1. 独立冻结 v4 + 历史 v5 的完整旧表行与 schema 保留，含课程进度、听力成绩、录音元数据和独立合成关联；
2. 冲突表导致追加迁移回滚，原始库字节与自定义内容保持；
3. 两 profile 的相同 ID/收据不串，两个写入句柄的 CAS 冲突；
4. 批次中途失败不保留半张卡或收据；
5. 零条提炼、编辑/删除后迟到重复回执；
6. 完全独立的新进程离线重开，检查卡片与回执、元数据和合成文件哨兵；
7. App backing 来源与固定 owner 约束；
8. 未来版本、非法来源与缺失 owner 的拒绝。

上述不是 Swift、GRDB、原生 App 或真机验证。Swift/Swiftc 不在此 Windows 机的可执行路径中。需在最终组合提交核对并执行 **6 个新增 SwiftPM/GRDB 用例** `PersonalKnowledgeStoreTests`，及 **2 个新增 App hosted 用例** `CourseAIKnowledgeDurabilityTests`。前者验证正式迁移、各句柄、真实错误和新 macOS sqlite3 只读进程；后者通过真正生产桥接和原 AI 提炼/编辑/删除/重放路径（只有模型响应是合成值）。保留既有具名清单及跨进程门禁。旧库文件为独立冻结 v4/v5 夹具，不从本次 v6 迁移生成；“07F”样本仅为不归属本迁移的模拟元数据，非正式 07F 验收。

**待验证：**最终合并 SHA 的原生 Swift/GRDB、数据升级故障隔离，以及 iPhone 原 App 身份覆盖后的真实离线重开和旧学习/录音保留。不得以本分支的 Windows 证明或旧 R3 合成 IPA 代替。界面需要在出现“库不可用”时明确说明原因，不定位为“无卡片”。本轮未读取真实凭据、数据库或录音，未推送、签名、安装、发布或触发构建。

工程复审补充：知识快照用 ARC 弱引用核验原 `StudioDatabase` 实例，而不是记录可能复用的内存地址。持有快照不会延长数据库连接寿命；原句柄释放后，同文件重新打开和不同文件的新句柄即使 owner、generation 和内容相同，也不能使用旧快照写入。新增原生测试 `testReleasedIssuerSnapshotCannotMutateReopenedOrUnrelatedStore` 同时检查拒绝后数据未动，以及当前句柄的正常快照仍能写入；截至本次本地复跑，Windows SQLite/源码专项仍为 8/8，SwiftPM 原生专项清单由 6 增至 7 项，另 2 项 App hosted 不变，均未借此宣称原生通过。
