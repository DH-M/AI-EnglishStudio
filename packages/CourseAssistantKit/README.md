# CourseAssistantKit · 真实课程 AI 业务层

此目录是供课程 App 引用的本地 Swift 包，不是 App、测试宿主或可安装产品。业务基础为 `518ce7df2853c025292df9a594558b60684e992e`；知识详情 SwiftUI 状态逐项声明承接 `490e747` 的修复。`CourseContractV1.swift` 是既有契约的原始 Git blob `89f7aba56319040fecf9181be47c4c9cee2661b0`。同一产品不得再编入旧 prototype 的第二份契约。

## 课程接线约定

- App 生命周期持有同一 `AI08CourseRuntime`，用 `init(supportDirectory:repository:captureBusy:online:)` 注入本机应用支持目录、当前本次用户范围内的正式持久仓储和真实录音状态。实际数据库由应用层负责，不由模型提供账号或主键。仓储不可用时显式使用 `AI08UnavailableKnowledgeBacking`；页面提示读取失败、提炼不发起，不将内存当作保存成功。
- 助手默认关闭，配置元数据与本机 Keychain 分离。仅 DeepSeek 的固定服务；打开、切换课程、返回前台和恢复网络均不触发验证、聊天、自动重试或更换服务。配置诊断需发起用户操作，本轮开发未调用真实服务。
- 宿主只提交当前屏幕可见、允许外发的上下文和页面 token。课程入口调用 `openCourse(host:entry:token:reference:currentToken:referenceIsCurrent:)`，禁止用自由会话当作受限题的降级入口。仅非课程空间可调用 `openStandalone()`。宿主衔接 `hostStateChanged/pageChanged/background/foreground/shutdown`，并保持同一暂停所有权；收起不是结束，不恢复课程音频。
- 面板 `AI08AssistantPanel(engine:selected:storageNote:hostHelpTitle:hostHelp:)` 观察同一引擎；自定义帮助必须是真实宿主能显示的内容，而非 AI 回复。浮窗和工具栏备用入口均使用 `courseAI.open` 标识。
- `AI08KnowledgeView(repository:audio:aiEnabled:canOpen:open:ask:onDetailDismiss:resolveCourseSource:)` 观察实际仓储，AI 关闭/离线仍可本地阅读、编辑、删除。pending 追问/来源跳转在详情真正关闭回调后由宿主按当时 token 重验并打开。卡片追问用 `openCard(_:host:token:displayedReference:currentToken:)`。真实持久范围为 `.personalDatabase`。模型产物使用同一会话/模型的独立许可，原子写入后才显示已保存；不存完整对话。已发出的请求无法撤回。
- 配置和凭据具有独立正式命名空间；不查找、不迁移诊断原型 Key。不要在开发运行、测试数据或报告中使用用户 Key。卸载保留、升级覆盖、签名身份由最终安装和真机验证决定。

## 验证界限

Windows 入口：`python -B -X utf8 Checks/test_course_assistant_boundary.py`。这些是 14 项源文件、边界和清单守卫，不是 Swift 或真机结果。精确的 77 个 XCTest 用例见 `Checks/native-cases.json`。测试专用合成宿主、传输、凭据与内存仓储仅在 `Tests/` 中；iOS 测试宿主需收集整个 `Tests/CourseAssistantKitTests`（含四个 Support 文件）。它们不依赖访问真实服务。Swift 编译、iOS 集成、真实课程端到端、IPA 和真机均须分别验收。此前合成 B R3 的结果不能用作此产品证据。

复审补项：未就绪的个人库 slot 实现 AI08KnowledgeBacking.canPersistExtraction 并在变化时通知 engine.extractionAvailabilityChanged()；授权、结束/闲置、异步实际派发分别检查。真实网络状态未确认时 await waitForInitialReachability()（最长约一秒，nil 不等于离线）；注入的测试状态立即返回。来源 resolver 返回 nil 时不回退；同卡显式选择不同可见句不共享撤回身份。
