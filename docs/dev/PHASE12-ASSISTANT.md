# 12：前台语音与翡翠光晕助手

基线为真实课程 R4，原 App 的课程、GRDB、录音、知识卡、配置和 Bundle ID 不变。新版本号 **0.1(12)**。本地工作树不自动推送或分配 macOS；以候选构建的实际源码印记为准。

## 合同与文件归属
- 窗口一：StudioCourseAssistant / StudioDock12 在现有 AppContainer 中单次持有语音与引擎；StudioAssistantSurface 注册当前学习位置，StudioDockRenderer12 只在最上层合规页面呈现一个非模态助手；StudioDockPanel12 独立观察流和轮次。宿主代码及工程/验收清单单一写入。
- 窗口二：CourseVoice12、DeviceCourseVoiceIO12、CourseVoice12Contract 在 CourseAssistantKit。复用现有锁定模型、授权、会话和持久化。同意与实时授权/语言能力独立。详见包内 [能力核对](../../packages/CourseAssistantKit/VOICE12-CAPABILITY.md)。
- 两端冻结语义：同会话三态；收起只改形态，不因此停止已授权语音，不发请求或提炼。切页先撤销旧轮次和引用，再用新 token 与当前知识卡 revision 重绑。受限题不出站答案、标题或原文；删除引用不得复现。课程录音、示范和播报的获取/释放先于实际进入音频设备；前后台、设备输出变化显式处理。
- 语音明确退出或点击结束时停止采集/播报、取消未完成请求。语音与文字共用绑定。讨论退出用语或候选歧义不得静默结束；无可靠识别或引用无效不发请求。仅在用户同意时走有限同模型提炼。

## 覆盖与验证边界
确认图 02 用于视觉方向，不当截图：矢量翡翠渐变、暖金描边与状态图形，默认 52pt，使用现有安全几何定位；紧凑面板不铺全屏遮罩，可保留课程内容的点击/滚动。全尺寸键盘、动态字号、减少动态和 VoiceOver 需实机复核。课程层管控适用页、词卡/知识库详情的呈现权；凭据编辑不采集。初版不支持后台唤醒、自然插话或边听 Sam 边自动提交。
- 保留 239 原生 iOS、59 host、24 张 R4 具名截图旧门禁；新包语音测试、共享宿主测试、三态导航 UI 和 3 个新场景另加，不得以静态检查代替实际执行。
- 原生项目生成、Full、截图逐张审查及本次同 SHA Candidate 由集成主办核验。上次 R4 的验收不可转移。
- 真机验收：同身份覆盖和旧库/录音、真实端侧中英文识别可用性、安静/噪声/停顿、多轮连续听答、语音结束、后台/锁屏、来电/耳机/蓝牙、VoiceOver、大字号/键盘、减少动态效果。API 的真实费用和请求只可由用户主动决定，不在 CI 使用私密材料。

## R1 host-launch timeout and R2 local candidate (2026-12-27)
- Frozen R1 a9263fa, manual Full 52048673194/1: the standard Intel runner and iOS 18.5 simulator booted, 59/59 host tests passed. The simulator installed the real course app and issued the first hosted XCTest launch at 03:29:03 UTC. No PID, completed launch, first case or UI/Kit scheduling is proven by the retained diagnostics. A 135-minute step timeout closed the run at 05:29:59; no Release or IPA. A debugger-wait option in the request is not evidence that LLDB caused the hang.
- The new R1 root view eagerly took an AVAudioSession route snapshot on first appearance, before an assistant or audio was in use. R2 keeps the same course tree and waits for a ready assistant voice object before mounting its app-wide route monitor. Device/capture ownership and per-player route handlers remain independent. The pure SwiftUI cold-path change removes a real synchronous audio-service dependency, not a proved postmortem cause.
- Only the hosted Full wrapper monitors the observed single first-host staging launch. If the same pending request/empty stdout/empty other-target schedules persist for six minutes, it records a failing diagnostic, terminates its owned xcodebuild and exits 124. Cold build time does not count. Changed evidence or test output disarms the guard. Unrecognised staging follows the ordinary outer timeout. No test selection, substitute, retry, higher budget or acceptance exception: the existing narrow AX retry remains gated on its own exit 65 signature. R2 requires all 258 native cases, 59 host cases, 27 named screenshots, cross-process, resource and Release gates on a fresh authorized SHA. Windows replay is not an iOS pass.

## R2 → R3: two observed native UI failures

R2 Full 52064857633/1 on `f6fc049` started the real iOS 18.5 host and ran every target: 131/131 App, 35/37 shell UI and 90/90 assistant (256/258); 59/59 host. It did **not** time out. The two failed checks prevented screenshot verification, cross-process verification, Release and Candidate.

* The compact panel and guidance were rendered. The actual XCResult AX hierarchy gave the collapse, resize and end buttons the same parent identifier `courseAI.panel`; this failed **before** the nonmodal tab taps. Move that marker to the existing accessible title. Give each header button a 44×44 rectangular hit region and verify its own AX size, label and identifier (the original AX frames only covered the glyphs). The original three-form test now verifies the three distinct, hittable buttons before continuing the unchanged real navigation, location, resize, collapse, end and three screenshots.
* The P4.2 prototype completed both learning steps and the original relaunch. In the preference sheet, the reward switch was a 356×31 composite at (17,683); the activation point was the row center (195,698.5), not the native trailing control. In the last app hierarchy the switch was still on and the growth record visible. The attached interaction recording shows the orb covering the actual trailing switch. The toolbar tap did close the sheet; keep this proven action. Preserve one labeled native switch with a control-sized frame, make its separate title area tappable, and reserve the interactive goal and reward rows for the course (exclude the assistant ball). Keep one real switch tap, verify the actual 1→0 transition, tap the existing close control, wait for sheet dismissal, then retain the summary and post-relaunch checks. Do not infer a specific intercepted touch or a database failure from these logs.
* Same real app, same schema, same audio/voice and frame budgets; no changes to exact 258 iOS / 59 host / 27 named screenshots, 109 course assets, timeouts, workflows or same-SHA IPA gate. Windows source checks do not prove native accessibility or device gestures; a fresh approved Full is required.

## R3 验证时点更新
依据 2026-12-27 16:18 所有者指令，前一节对“下一步直接 Full”的表述已被替代。当前先执行固定范围的原生专项。专项成功后由所有者单独选择体验 IPA 或阶段收尾 Full，正式候选不绕过 Full。[专项执行、证据与交接](PHASE12-FOCUSED.md)。
