# P0-01～03 原生验证结果

验证源码 **7e9336714becb763802c36617f14d901b72b8172**。[GitHub Actions 复测](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50246128165)；[原生测试日志与证据包](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50246128165/artifacts/17203173663)（私有仓库，证据包保留 3 天）。

- Xcode 16.4 (16F6)，iOS 18.5 / iPhone 16 **模拟器**。这不是用户的测试机，实体测试机是 iPhone 12。
- 7 项原生 SwiftPM XCTest：合成数据库 CRUD、旧库迁移并保留原数据、事务回滚、未知迁移拒绝、并发更新、缺失行、关闭重开。
- 5 项 iOS 宿主 XCTest：最小 SwiftUI 启动与交互、沙盒数据库重新打开、探针显式启用、缺库与重复写入保护。
- 1 项 iOS 模拟器独立进程重启：实际终止已保存合成数据的 App，重新启动由不同进程调用 GRDB，成功查到同一条记录。无真实用户数据。
- 两边解析的 GRDB 7.6.1 修订一致：`8ba1bc9a96afc731a000fd4136dd13a5a46297bd`。
- 首次失败和独立复审见 [P0-REVIEW](P0-REVIEW.md)。测试工单命令见 [P0](P0.md)。

**结论：** P0-02 的原生构建与 P0-03 的数据库 Spike 通过；P0-01 的部署目标/设备安装环境仍有待确认项。整阶段未完成：P0-04 硬件录音、回放、权限和离线识别须在 iPhone 12 验证，不能用 Simulator 代替，不自动签名或发布。
