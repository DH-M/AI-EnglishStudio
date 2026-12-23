# My Room · P4.2 集成 v2：离线浏览器体验

**用途**：在 Windows 11 的 Edge 或 Chrome 双击单个 HTML，从认识房间、听 Sam 说、点选或摆放、词卡和分段精听，走到本轮小结。也可从「分段重练」进入变化练习。动作不靠麦克风，关闭 Wi-Fi 也能使用。Edge 为本批的实测入口；手机 Safari、iOS 原生、真机听感和真实手势不由网页测试证明。

在项目根目录执行：

```powershell
node prototypes/p42-integration/build.cjs
node --test prototypes/p42-integration/model.test.cjs prototypes/p42-integration/browser.test.cjs
```

构建输出：`artifacts/p42-integration/windows/My Room · P4.2 集成 v2（离线体验）.html`；如需另一份独立副本，将保留上述版本化文件名的新输出路径作为构建命令的唯一参数。**不要指定已有第一课文件作为目标。** 三张自动化截图在同一输出目录。临时 Edge 测试资料位于该目录的 `.qa`，不使用日常浏览器资料。用 `P4_EDGE` 可指定本机 Edge 可执行文件；不需要安装 Node 包或启动本机服务。

### 内容与保护边界

- 直接读取历史 V2 冻结课程 `ios/Resources/Courses/p42-formal/course-v2.json` 和清单指向的 AAC 资源，逐一核验 SHA-256，将同一份内容、媒体和原创房间矢量图内联；页面不请求网络。
- 4 项核心、16 项可选扩展，覆盖 6 个物品、3 种动作、2 类位置关系（3 个落区），19 个固定词块。不同阶段分段开放；迁移阶段使用另一组物品摆位。词块是独立示范，不声称来自原句切片。
- `localStorage` 的专用、版本化键只保存此网页的模拟会话、模拟奖励与偏好。刷新后可继续；浏览器之间不共享。清除浏览器资料、移动文件或更换浏览器可能令模拟记录不可见，不影响 iPhone 的正式记录。损坏、未知版本、冲突、超额均不静默清空或结算。
- 已确认显式支架后亲手完成可得模拟练习 XP，不被判断为独立听辨；只阅读、自动示范和跳过不会得分。扩展练习不增加核心 XP。重练保留模拟完成量及当天去重。原生持久化、迁移及专业发音审核必须单独验证。
- 真实浏览器测试用隔离 headless Edge、文件 URL、桌面鼠标与小屏触控，显式设置 offline、统计 HTTP 请求、读取 AX 树、解码随包音频并覆盖自然播放与异常路径。10000 条历史的测量仅是合成 JSON 开销，不推断 iPhone 性能。
### V2.0 增量（2026-12-23）

- six Sam word-only prompts and six Kristin cards, card-linked isolated rounds, optional guided temporary actions, legal random challenge from practiced tasks and actual room positions, cross-day browser queue, local translations and factual summary. Independent play and the 4+16 original tasks retain their own totals.
- The v2 HTML uses a separate v2 localStorage namespace. Do not overwrite the v1 HTML; its simulation records remain with that version. No browser facts import into iOS.
- Browser media timing is separately reproducible with `node scripts/p42_audio_timing.cjs` (mute playback for measurement, not an auditory review). See the content record for source/rights and timing method.

07H 后本目录仍是已验收 Windows V2 历史回归，故读取逐字节冻结的 course-v2.json；不作为当前 iOS Kristin 独立单词规则或新版 Windows 听说整合版的实现。本地测试仅生成仓库 ignored artifacts，不修改已认可的 Windows 成品。
