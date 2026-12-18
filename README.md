# AI English Studio

个人 iPhone 英语听说练习工具。先听懂场景里的英语，再按指令做选择、回听自己的口语、尝试不看提示表达和复习。翻译只作为可选提示，不做语法背诵；免看屏听力与互动学习保持分开。核心学习离线可用，AI 不是入口的前置条件。

当前是 **P0 技术验证**，不是可使用、可安装的 V1.0。此阶段不包含正式课程、登录、API 接入或发布包。

- [开发阶段和验收](docs/dev/ROADMAP.md)
- [开发环境](docs/dev/ENVIRONMENT_BASELINE.md)
- [P0 开发、测试和复审记录](docs/dev/P0.md)
- [原生构建、数据库和冷启动验证结果](docs/dev/P0-RESULTS.md)
- [iPhone 12 音频真机安装和测试](docs/dev/P0-04-INSTALL.md)
- [Windows：用 Sideloadly 安装 P0 测试包](docs/dev/P0-04-SIDELOADLY.md)
- [Xcode、数据库、音频和签名决策](docs/architecture/)

Windows 用于编辑、提交和复核；以真实 macOS/Xcode 模拟器测试确认 iOS 工程。以真实 iPhone 验证麦克风、录音回放和权限；不把模拟器或 Windows 结果当成真机验收。不提交任何个人录音、密钥、签名资料或原始学习数据。
