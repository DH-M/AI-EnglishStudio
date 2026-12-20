# AI English Studio

个人 iPhone 英语听说应用。本分支为 **P1 工程基础候选**，不是 V1.0 正式发布。首页、七个功能入口、依赖注入、随包合成资源验证和 P0 音频/本地交互探针可用；未实现的学习或 AI 功能明确为待开发。没有账号体系、AI SDK 或新模型。

- [P1 候选包、自动化测试和独立复审结果](docs/dev/P1-RESULTS.md)
- [阶段状态及验收边界](docs/dev/ROADMAP.md) · [P1 实施记录](docs/dev/P1-ENGINEERING.md) · [P1 真机清单](docs/dev/P1-DEVICE.md)
- [工程生成](docs/architecture/ADR-005-xcodegen.md) · [课程资源管理](docs/dev/P1-COURSE-RESOURCES.md) · [SwiftUI 骨架](docs/dev/P1-SHELL.md)
- [P0 基线](docs/dev/P1-BASELINE.md) · [已有真机证据](docs/dev/P0-04-DEVICE-MATRIX.md) · [Windows 个人签名方法](docs/dev/P0-04-SIDELOADLY.md)
- [开源评估](docs/OPEN_SOURCE_EVALUATION.md) · [依赖清单](docs/DEPENDENCY_INVENTORY.md) · [许可](THIRD_PARTY_NOTICES.md)

Windows 无需安装 Xcode；CI 固定 macOS/Xcode，生成原生工程并执行模拟器和真机构建。IPA 为未个人签名的 ARM64 设备包；需要自己签名安装。仅使用 iPhone 12 / iOS 27.2 做本轮验收，现阶段无需动用主力机。P1 候选交付后暂停，等待反馈，不提前进入 P2。
