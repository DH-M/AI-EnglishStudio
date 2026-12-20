# P1-OSS-04 · 原生应用入口与模块

本步只建设工程骨架，不是课程版本。应用、共享 Scheme、Bundle ID、最低系统和用户文件路径均沿用原值；P0 的 Debug 模拟器进程探针仍优先从原参数进入。本文是实现与检查说明，实际构建结果、commit、run 和 IPA 哈希见本阶段验收记录。

## 如何使用

- 启动到「今日」。列表可进入课程、开口练习、AI 教练、我的语料、学习进度和设置。未上线的课程、AI 和进度只显示说明，不生成示例学习数据。
- **开口练习 → 录音与英文转写**：沿用 P0 原生音频页。若首次弹出麦克风授权框，同意后再点一次录制；已有授权则点一次即开始。英文转写不是翻译，需用户主动操作；录音目录、权限策略、离线限制与 P0 相同。
- **设置 → 本地交互验证**：原 P0 点击和响应入口。
- **设置 → 随包资源验证**：检查 OSS-02 的合成 JSON、图片和短音频；这些不是正式课程。
- **设置 → 跨重启数据库验证**：首次只点「读取已有标记」，新安装应提示不存在；手动写入后完全退出再开，只点「读取已有标记」。读不到时不得用写入按钮代替通过。它只使用 App 支持目录下独立的 `P1DeviceCheck/synthetic.sqlite` 测试标记，无学习数据，无录音数据。

## 层次、依赖与数据边界

现有单个 App target 的源码根 `ios/SpikeApp` 下新增 App、Features、Domain、Data、Audio、AI、DesignSystem；资源按 OSS-02 管理。根级保留技术探针，避免迁移用户文件。SwiftUI 通过 composition root `AppContainer` 接受运行环境、数据库诊断用例、无网络的 AI 注册表和惰性音频入口。Feature 不创建数据库队列、网络客户端或密钥对象；设置页模型只调用用例、显示结果；测试可注入内存 Repository、模拟注册表和音频页。现有 P0 录音页面内部的 AVFoundation 生命周期仍由原控制器负责，不在 P1 重写。

`LocalDeviceCheckRepository` 是 actor；仅对用户显式写入的专属合成探针调用原 GRDB 技术包。读取通过附加只读方法，无新库、无迁移、不重置异常文件。原 `probe-v1/v2` Schema 和既有数据库测试未更改；不是 P2 领域模型、正式学习仓储或语料服务。AI 注册表在生产配置为空，无 SDK；不申请权限，不处理用户语音。所有个人录音保持在原 App 沙盒中。

组织思路参考 [Clean Architecture SwiftUI](https://github.com/nalexn/clean-architecture-swiftui/tree/9eca97b8cfff96a14084b564b1fefd949c93d232) 的展示/用例/数据访问分层与可替换依赖。实际代码是本项目独立实现；未复制该项目代码或资源，未引入 TCA、SwiftData、WhisperKit、FSRS 或 AI 客户端。

## 验证入口

- `ios/SpikeTests/AppShellTests.swift`：覆盖真实 App 宿主、七个功能入口、无 provider 默认配置、可替换依赖、首次读取不建库、重新打开读回、外来 SQLite 文件不被重置或迁移，以及音频入口不会在浏览其他模块时构造。
- `ios/ShellUITests/ShellNavigationUITests.swift`：启动真正的模拟器应用，导航至录音页（不触发麦克风），返回设置，再点击 P0 本地交互并核对响应。
- P0 的 XCTest、GRDB XCTest 和杀进程/重启读回检查仍执行。运行脚本和完整结果见 P1 CI 记录。用户在 iPhone 12 上的权限、离线转写、录音跨重启、同签名覆盖后的保留情况不能由上述自动化用例替代。
