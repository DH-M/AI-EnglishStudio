# 真实课程 AI 统一体验：本地接线及阶段门禁

**入口**：EnglishStudioSpikeApp → StudioShell → 原 Today / Explore / My Room；不是 CombinationLab。正式课程 Bundle ID 仍为 `com.dhm.aienglishstudio.spike`。本分支的版本 0.1 (11)，host `course-ai`。设置中显示实际 Bundle Info 的源短码；无已核实构建参数时标「未核验」。不得用本文件、旧交付或固定字符串代替真实 IPA / manifest 的校验。

| 路径 | 实际行为 |
| --- | --- |
| 今天/探索 → 正式听力、自由探索、词卡或结果 | 收起式原生助手，避开原场景控件；打开即暂停示范/循环/自动推进，关闭不重播或答题。正式练习用「继续原题」归还操作权。 |
| 已答反馈、回顾、自由探索 → 问这句 | 仅用户选择且已显示的原文。未作答时通用方法不含题目，普通问题走本地提示；实际展示原范围提示才入原本的 help/permit 规则。 |
| 本 App AI 设置 | 默认关闭，仅主动操作连接。统一 App 独立保存元数据和 Keychain 项，不扫描旧探针凭据；显示真实服务商/所选模型，分开授权发送和额外提炼。 |
| 我的知识库 | 同一正式学习数据库追加 v6，仅在知识功能被请求时启用；课程可先使用 v5。无数据时不造卡，失败不假称保存，关闭 AI 不影响检索、编辑、删除。 |
| 我的知识库 → 来源和发音 | 非当前可核实的来源显示不可用，不猜旧课。优先本地获授权的精确词条/短语/例句与声音；否则只用本机可解析的 Apple 英文声音，无则保留文字。 |
| 录音 | 从请求权限、准备直至文件保存完成阻挡助手、知识朗读，不接触语音/录音或音频路径。 |

**已核实来源**：P4.2 `b95a536`、公共 UI `829c232/35de980`、契约 `028cbdb`、AI 基础 `518ce7d` + 知识页单属性声明修复（旧 R2 `490e747`）。生产 Swift 包精确移植 `ea59ec9`，不引入探针、演示入口、临时假回复或重放旧用户配置。旧合成 R3 的 62 项不是本次原生依据；另见 [客户端与构建身份](COURSE-AI-BUILD-IDENTITY.md) 和 [持久化边界](REAL-COURSE-AI-KNOWLEDGE-STORAGE.md)。

**任务顺序**：本地接线与 SQLite/源码守卫 → 工程、教学分别复审和复核 → 锁定统一完整 SHA → 只对该 SHA 申请获准的免费 Public 模式 B（全量原生）与依其成功凭据的模式 C（未签名体验包）。没有新的准确授权不 push / dispatch；验证失败不交 IPA 不放宽旧清单。配置真实 DeepSeek、设备按钮/键盘/VoiceOver、真机录音与飞行模式验收仍由用户在最终同一包完成。既有原生证据不提升本分支状态。尚未开启 07F 正式口语开发。

**回退**：不要求卸载课程 App，不删除或重建 DB，不将旧代码装到已升级 v6 数据上。在相同 Team/Bundle、兼容新数据的修复 build 上前进；签名身份不同、Team/覆盖安装不确定时先停止，由所有者确认。未对用户设备、证书、密钥或真实数据库作任何操作。

音源边界参见 Apple [Speech synthesis](https://developer.apple.com/documentation/avfoundation/speech-synthesis)、[按标识解析设备上可用的声音](https://developer.apple.com/documentation/avfaudio/avspeechsynthesisvoice/init(identifier:))；文档描述平台能力，不等于已听测任一真实设备。
