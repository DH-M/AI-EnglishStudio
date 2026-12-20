# 开源项目调研与采用记录（ENG-P1）

对应设计 06 §§3–5。采用的是能解决当前问题的最小部件，不复制示例工程，也不把后续候选加进依赖树。实际验证见同分支的 P1 开发、测试和复审记录；这里不把上游文档当成 CI 或真机证据。

| 候选 | P1 决策 | 理由与边界 |
|---|---|---|
| [XcodeGen 2.44.1](https://github.com/yonaskolb/XcodeGen/releases/tag/2.44.1) | 保留等价性验证通过的生成路径；仅 macOS 构建工具 | YAML 声明 App、宿主测试、目录成员与 Scheme，适合 Windows 上维护。版本和发布包 SHA-256 双重固定；不安装到全局，也不把生成器打进 IPA。保留 P0 Git 基线可普通回滚。版本的 Xcode 16 支持只作选型依据，实际等价性须以 Actions 产物、测试和项目契约为证。 |
| [GRDB.swift 7.6.1](https://github.com/groue/GRDB.swift/releases/tag/v7.6.1) | 沿用 P0 已验证的版本与 revision | P1 不改数据库 schema 和用户文件位置。本地 SPM 包及实际 Xcode 解析均必须匹配批准清单；正式 Repository 与迁移留 P2。 |
| [Clean Architecture SwiftUI](https://github.com/nalexn/clean-architecture-swiftui/tree/9eca97b8cfff96a14084b564b1fefd949c93d232) | 仅参考架构和测试 | 借鉴呈现、业务与数据访问分层和注入测试替身的结构。保留本项目 MVVM + Use Cases + Repository、GRDB 和 Apple 音频栈，不复制其源码、SwiftData、联网 Demo 或测试依赖。 |
| SwiftLint / Tuist / 完整 TCA | 本轮不采用 | 固定、可读的工程与 CI 校验已覆盖本轮范围。暂不增加配置体系、下载面与额外编译依赖。 |
| CMUdict / WhisperKit / whisper.cpp / AI SDK / FSRS / Anki 等 | 未引入 | 等对应阶段再评估兼容性、许可、隐私和真实设备收益，不预装。 |

操作边界：构建不读取 Windows 参考目录、不依赖已生成工程，也不读取用户个人录音。随包测试图片、JSON 和短音频仅为原创合成的技术验证 fixture，不是正式课程。将来增加课程资源，须先记录出处、许可、版本、校验及教学审核。
