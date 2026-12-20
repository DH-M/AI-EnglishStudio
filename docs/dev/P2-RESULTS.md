# ENG-P2 测试、修复与候选交付记录

**状态：自动化验收通过，P2 待 iPhone 12 真机反馈。未进入 P3。** 用户已于 2026-12-20 13:01（UTC+8）确认 P1 真机整体验收。P1 文档归档提交 d53a581；既有代码基线 8ec7c58。

|核验|结果及证据|
|---|---|
|Windows 工程工具|21/21，构建、资源、私有事件授权和测试证据验证，不是 Swift 原生测试。|
|生成工程与依赖|GitHub macOS，Xcode 16.4 (16F6)，XcodeGen 2.44.1；两次生成工程、实际源码加入/删除验证、固定 GRDB 7.6.1（未升级）通过。|
|SwiftPM / GRDB|27/27，无跳过、绝无只按数量放行：7 项 P0、12 项正式 Repository、8 项音频。覆盖真实 GRDB+SQLite 历史库升级、失败后事务/DDL 回滚、独立连接并发、未来/损坏库拒绝、逐维证据、复习历史、音频关系、恢复与受控磁盘满。|
|iOS App 和交互|iPhone 16 / iOS 18.5 模拟器：20/20，包括 P0/P1 原有 15 项、4 项 P2 App-hosted 和 1 项 P2 XCUITest。真实 UI 进入设置、写合成样例、终止、重开、只读核对相同库和音频。P0 另在两个真实模拟器 App 进程中确认已提交行持久化，写 PID 17821、读 PID 17909。|
|设备构建与制品|Release iphoneos / ARM64、最低 iOS 17、Bundle ID `com.dhm.aienglishstudio.spike`、版本 0.1 (3)。构建/重签前的应用包通过资源白名单、版权说明、权限描述和二进制平台核验。CI 未安装到手机，未使用个人签名。|

## 候选包

- [构建运行 50584517706](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50584517706) · [下载私有 IPA 制品](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50584517706/artifacts/17349476465)。GitHub 制品保留 14 天，当前到期 2027-01-03 05:15:09 UTC；压缩包内含 IPA、SHA-256 与 package.json。
- 源码：`cb5ddb6c53424520d8e4886403127cdad720eeef`（feat/p2-local-data）。归档文档提交可能在上述提交之后，不更改安装包的构建来源。
- 文件：`AI-English-Studio-P2-unsigned.ipa`，2,032,832 字节，SHA-256 `f614a0c46e63fac67cb157071ff50b3510d2399286c666f8ae1e74d654c31319`。
- 本机已下载并复核 IPA、SHA sidecar、manifest、ZIP CRC、ARM64 Mach-O、原版权和资源，包内无用户录音或数据库。Windows 副本：项目下 `artifacts/ios-p2/50584517706/`。用 Sideloadly 对测试机本地签名，覆盖 P1、不要先卸载。

## 问题、修复与重审

首轮原生运行 [50584332409](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50584332409) 因复习历史解码助手不可见未能编译。将 decoding 统一放回持久化适配层并重跑；未把失败的运行当成通过。独立审查覆盖迁移前旧库识别、六维掌握度/复习历史、音频半写故障、只读整理与同一片段的幂等重试、正式库和合成库隔离、P0 回归；修复与交叉复核见 [P2-REVIEW](P2-REVIEW.md)。

[实现记录](P2-ENGINEERING.md) · [数据模型/恢复边界](P2-DATA-MODEL.md) · [音频生命周期](Audio-P2-lifecycle.md) · [真机清单](P2-DEVICE.md)。受控故障点并非真实设备断电；没有将模拟器当作真实麦克风、设备端识别可用性或 iOS 27.2 测试。仅用户真机反馈可释放 P3 门槛。

本页保留首次 P2 候选的构建记录。用户已反馈部分实机结果；最后一个副本专项的实现、原生回归与当前验收状态见 [P2 收尾](P2-CLOSEOUT.md)。
