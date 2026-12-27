# 第 14 单 · R5 语音与键盘整改

分支 `codex/integration-course-ai`，起点 `f24b93829afbdd89dac332abe308c6df948a0c46`。冻结 SHA 以包含本记录的提交和交付回执为准。未改课程内容、数据库、旧录音、Bundle ID、签名方式和正式构建门禁。旧 R5 证据保留。

## 工程与隐私复审

检查了权限任务、前台事件、页面租约、请求 ID、播报回调和课程占用。系统授权中短暂 inactive 只允许权限流程完成，需主动继续。真正后台仍撤销旧代际。设备适配坚持端侧识别，检查输入和引擎启动，仅在内存维护状态码。没有新增原音上传、聊天落盘或真实服务验证。固定问题仍由原策略生成，提示按已呈现回执计入。同题保存短暂失去准入时只保留提示已显示的标记，换题清除。

模拟配置只在 Debug 模拟器、UUID 隔离工作区和专用启动参数同时成立时安装。使用临时库、内存凭据、本地传输与合成语音。生产包二进制扫描拒绝测试参数和夹具符号。v2 收据按目标、用例、设备、截图和 SHA 核验，拒绝空选择、旧三例、缺项、重复、失败或跳过。体验审计额外核对版本与截图归属。Windows 静态复审不能证明 Release 实物或 Swift 类型检查。

## 产品与交互复审

| 编号 | 落地与验收方法 | 当前结果 |
| --- | --- | --- |
| A01 | 未答题说明、固定策略与本题提示，回原题。UI-04 与拒绝帮助测试 | 已改，待模拟器 |
| A02 | 页面可用区与键盘上沿取交集，底部对齐，真实键盘框和点击检查 | 已改，待 UI-01、03，未复现原图 |
| A03 | 标题、独立滚动历史、固定输入和停止区。仅新回复完成时定位末尾，完成键收键盘 | 已改，待 UI-02，紧凑栏字号有上限 |
| A04 | 分阶段提示，临时失活后主动继续，后台迟到授权不启动 | 已改，待 VO-01、04。真机根因未确定 |
| A05 | 真正结束后重新绑定回待启用，收起保留原状态 | 已改，待 UI-03、VO-02 |
| A06 | 区分未开启、无可提炼问答、提炼未完成、无新增与保存失败，未改默认同意 | 已改，待提炼专项 |
| A07 | 纯文本移除成对双星号，支持复制，朗读同样处理，无 HTML 或外部加载 | 已改，待长回复和 VO-03 |
| A08 | 固定方法走统一请求和朗读协调，开关、重复点击、取消与迟到回调 | 已改，待 VO-03 |

## 原生专项清单

仅手动 focused，标准 macos-15-intel，Xcode 16.4，iPhone 12 / iOS 18.5。原三例先列。新增三个 UI 流程依次覆盖 UI-01/02、UI-03、UI-04，宿主覆盖 VO-01/02，包内固定方法和语言失败覆盖 VO-03/04。真实键盘键入 hello 与 again，由本地传输核对文本和轮次。中文英文混合字符串另由包测试覆盖，拼音组合待真机。

- `EnglishStudioSpikeTests/LaunchProbeTests/testSpikeEntryLoadsInNativeAppHost`
- `EnglishStudioShellUITests/CourseAIJourneyUITests/testJadeDockThreeFormsKeepCourseNavigationReachable` → Course12-JadeOrb, Course12-Compact, Course12-Expanded
- `EnglishStudioShellUITests/P42PrototypeUITests/testListeningAssistanceAndTapPlacementPersistAcrossRelaunch` → Focused-Reward-On, Focused-Reward-Off, Focused-Reward-AfterRelaunch
- `EnglishStudioShellUITests/CourseAIJourneyUITests/testConfiguredKeyboardAndLongReply` → Dock14-Keyboard, Dock14-LongReply, Dock14-Dismissed
- `EnglishStudioShellUITests/CourseAIJourneyUITests/testConfiguredLargeVoiceSwitchAndReopen` → Dock14-LargeKeyboard, Dock14-Reopened
- `EnglishStudioShellUITests/CourseAIJourneyUITests/testConfiguredRestrictedListeningHelp` → Dock14-Restricted
- `EnglishStudioSpikeTests/CourseAIEndToEndTests/testDockPermissionInactiveBackgroundAndFreshReopen`
- `EnglishStudioSpikeTests/CourseAIEndToEndTests/testDockCollapseAndRetargetPreserveSessionWithoutSendingOldContext`
- `CourseAssistantKitAcceptanceTests/AI08KnowledgeTests/testEndToEndSameModelExtractionWritesOnlyValidatedCardsAndTrueStatus`
- `CourseAssistantKitAcceptanceTests/AI08SessionTests/testDeniedCancelledAndStaleHelpNeverBecomeRenderableOrRecorded`
- `CourseAssistantKitAcceptanceTests/AI08SessionTests/testRevokedExtractionConsentSurvivesReopenManualAndExpiryWithoutCall`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testApprovedHumanContextMatchesPreviewAndCannotLeakIDsAfterWithdrawalOrRestriction`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testClearExitStopsOnceAndDiscussionOfCommandIsAnOrdinaryQuestion`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testCoursePlaybackAndRecordingHaveIndependentPriorityAndRejectCapturedAudio`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testEarlySystemFinalPreservesThinkingPauseAndAppendsFollowingSegment`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testLocalLanguageFailureKeepsTextAvailable`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testMissingReferenceAndRestrictedPageCannotReuseOldAnswerOrLateSpeech`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testModeSwitchAndCancelIgnoreStaleSpeechAndLateProviderCompletion`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testNoGrantNoDevicePermissionAndLatePermissionCannotStartAfterBackground`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testNoisePartialAndLowConfidenceNeverSendOrSilentlyEnd`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testPermissionDeniedLeavesDeviceSilentAndTextStillUsesOriginalEngine`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testRestrictedStrategyReadSwitchAndLateCancellation`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testRevokingModelOrSendingConsentNeverAllowsAutoResume`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testSynthesisCancellationAndAudioInterruptionRequireExplicitRecovery`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testTwoHandsFreeTurnsWaitForCompletedReplyThenSpeechFinishBeforeMicRearms`
- `CourseAssistantKitAcceptanceTests/CourseVoice12Tests/testWaitAndAmbiguousExitStayLocalUntilExplicitContinueOrEnd`

## 执行状态与真机短单

Windows 工程 157 项、包边界 19 项。未取得本轮精确 SHA 的远端授权，原生待执行，无通过、失败、跳过统计或截图。成功需核对全部 12 图与官方收据。原生失败保留日志、xcresult、失败截图及启动阶段，不自动重跑。未打包，无 IPA 校验和。未运行 Full 或 Candidate。

iPhone 12 待机主按原签名流程验证，不卸载或清库。Today 核实两项权限及主动启动，试中英文端侧识别。试中文候选、多行、发送、长回复及收键盘。本人允许真实服务后再做两轮问答、播报与再听，核实课音、录音、来电、切后台、结束与重开。仅反馈页面、权限结果、语言和最终状态文字。

## 首轮图审与补正

c19e19e761faba33b41b1fc1dbf974787917898b 于 52110987327 首次运行 26/26，失败、跳过均为零。收据和 12 图摘要已校验。逐图检查发现两张键盘图虽可输入发送，但标题与课程重叠，消息区塌缩，输入行落在材质外。大字号另出现系统滑行输入引导。交互复审不通过，未打该版本。保留原证据。

补正只改变键盘出现时的下边界计算。使用键盘上沿换算到宿主局部坐标，避免对已缩短的区域再扣底部安全区。正常与大字号检查新增标题、消息区、操作区顺序、消息区最小可见高度、输入框到键盘间距，原断言全部保留。新提交须重新验证，旧收据不复用。用户已选择验证通过后直接出同提交体验 IPA，不跑 Full。

## 第二轮实际结果与测量修正

5ffe96dcf466fd48009812b09e4921551088e697 的 52114470506 运行 26 项，24 通过，2 失败，0 跳过。两项分别为普通和大字号键盘用例，失败于新增间距断言。原始 xcresult 两段失败录像末帧均为完整面板，输入框位于候选栏上方约 20 和 17 pt。AX 间距为 70 和 66.33 pt，相差约一个 50 pt 候选栏。未签发成功收据，未打包。

保留 60 pt 上限，改为按系统 keyboardFrameEnd 的屏幕上沿核算。只有模拟器 Debug 已配置夹具在键盘出现时通过辅助功能值提供该原始坐标。仍核对 XCTest 键盘边界，并新增两坐标差上限、全部主控不遮挡候选栏；没有变更生产几何或重试失败用例。失败诊断覆盖全部具名 UI 流程。

## 第三轮启动现场与单击修正

50bb5415f7673b48d8437f797784cf8887ea3838，52119607164，25 通过、1 失败、0 跳过。大字号键盘、重开和受限帮助已过，所有宿主与包测试通过。普通字号用例在 consent14 第 141 行未找到开关。第一次点击已合成，点击后两次 AX 快照仍是 courseAI.open，未进入面板或键盘步骤，不能据此断言具体系统事件丢失原因。

浮球改用同一手势按位移判定，保留 8 pt 拖动门槛，静止释放不再依赖 TapGesture 与 DragGesture 竞争。取消时由 GestureState 复位，保留辅助操作、课程避让和专用侧栏。测试保留单击和发送同意断言，在查同意开关前单独验证面板出现，不加第二次点击。未改变前两轮确认的面板边界和语音协调。
