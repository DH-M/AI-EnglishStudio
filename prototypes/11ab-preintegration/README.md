# 11AB 隔离合成预集成

这是本地可回退的**组合试验**，不是正式 App、可安装 IPA 或 P4.3。只选取窗口二包的 Package.swift、Sources/AI08Core 和 Tests/AI08CoreTests；不引入探针应用/临时授权工作流、工作树内容或用户库。窗口一的公共 SwiftUI 按钮、Toggle、写锁直接从同一仓库源文件编译，不复制样式。宿主默认使用 DisabledAssistantHostV1；“Toggle local mock”只启用确定性的本地提供方，仓储为内存。试验没有到网络传输、Keychain、麦克风、真实课程数据库的运行时接线。

## 验证顺序

1. Windows：`python -B -X utf8 prototypes/11ab-preintegration/checks/test_combination.py`。运行7项SQLite实验、5项工程源/连接约束、3项具名结果校验器正反例。这不是 Swift 或 UI 运行。
2. `python -B prototypes/11ab-preintegration/checks/named_gate.py --list` 输出冻结的全部具名原生用例，自动对照本次源码。名称增减需显式审查并更新 named-tests.json。源文件及用例登记本身不能证明执行。
3. 获准的 Intel macOS/Xcode 16.4(16F6)、iPhone 12 模拟器 iOS 18.5、XcodeGen 2.44.1 的**干净一次性检出**，运行 `bash prototypes/11ab-preintegration/run-native-local.sh`。前置安装需另行核验工具来源；本脚本不下载依赖、不签名、不连 GitHub、不启用工作流。生成独立工程，保留编译/测试日志与 XCResult，退出只清理自己新建的模拟器。测试未匹配、重复、失败、跳过、错误设备或标题虚构都不能计通过。
4. 先验证空助手、三个录音忙期和关闭后的主动继续，再观察真实渲染控件：一般状态点一次播放/翻译/开关仅对应计数变化；模拟短写期间保持兄弟控件外观，实际坐标触摸不触发；明确长写信号才显示不可用；释放后能操作。屏幕录制/VoiceOver应在隔离合成设备上复验；XCUITest 的 AX 查询和短写期间的 enabled 并不证明肉眼零闪烁。
5. 组合验证是3个具名UI与同版本59个AI模块用例；不是正式课程的152项原生全量门禁。真实问答宿主仍由窗口二独立管理，其 UI 测试/GRDB 实验、源清单和历史14/14均不应与此宿主的62项混作一次验证。这里不产生 Mode B/C 证明，不出 IPA，不恢复自动构建。真实服务只由用户在另行获准的独立体验包内主动操作。

## 存储试验

`checks/profile-candidate.sql` 是独立候选结构，不分配正式 GRDB 迁移号。卡片、回执、日期/场景索引均以可信本地 profile 分区；绑定每次选择的 generation，返回同一位用户也不复用上次会话。模型永远不能传入 profile、数据库主键、迁移或动作。合成测试复用冻结 v4、实际 v5 DDL 和显式演示的 07F 录音关联；逐表比对、重新打开序列化内存库，拒绝未知 schema、错误身份和文件数据库。实验 DAO 只验证事务和访问隔离，不是 UI 层和正式 GRDB 的实现，不能发布。正式迁移前还需要未知/损坏实际文件的只读守卫、迁移编号、事务内重验、稳定本地当前档案 provider、GRDB/跨进程原生验证和真实授权。
