# ENG-P1 / OSS-00 回归对照

基线为 `spike/p0-ios@f55e997b9e01bbdb1fbecef0eea1842f0e2bc717`；干净工作树创建 `feat/p1-foundation`，不移动或覆盖 P0 分支。读 01/02 产品教学边界，03 分层与隐私，04 Windows/macOS+真机，05 工程阶段和 06 §5/9 的顺序；不复制设计文档中的私有数据。

P0：Xcode 16.4 (16F6)，iOS SDK/Simulator 18.5，iPhone 16 模拟器；iPhone 原生最低 iOS 17、设备家族 1、Swift 5。工程/共享 Scheme/产品名 EnglishStudioSpike；宿主测试 EnglishStudioSpikeTests，编译配置 Debug 与 Release。App bundle ID com.dhm.aienglishstudio.spike，测试 ID 后缀 .tests，展示名 AI English Studio，版本 0.1 (1)，权限键 NSMicrophoneUsageDescription/NSSpeechRecognitionUsageDescription，测试宿主为 EnglishStudioSpike.app/EnglishStudioSpike。自动签名设置仅用于可能的个人安装，CI 禁止签名。SQLite/GRDB 7.6.1 固定 8ba1bc9a96afc731a000fd4136dd13a5a46297bd，无 schema 升级。正本流程 .github/workflows/p0-ios-spike.yml 及 scripts/ci-p0-*；Release-iphoneos/EnglishStudioSpike.app → Payload/EnglishStudioSpike.app。

已核对[历史 50247993809](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50247993809) 成功，源 af8b2de：7 项 GRDB、6 项 app-hosted XCTest、两进程读回、无签名 arm64 设备构建、IPA 产物 1786071 字节，SHA-256 c6481967015f0e228b0fe9a0b90a0247677ab787229f48e8de401a05e38be19c。af8b2de 至 f55e997 仅文档变化。此为可对应的基线记录，不是本轮 CI 结果。真机只报告反馈范围，见 [矩阵](P0-04-DEVICE-MATRIX.md)。

回滚：保留原分支及完整历史，可独立检出上述 SHA；P1 的迁移、资源、CI、骨架分别提交。已推送的提交如需撤销，使用普通 revert，不强推。不得变更 App 签名身份、bundle ID 或删除用户数据来“通过”迁移。
