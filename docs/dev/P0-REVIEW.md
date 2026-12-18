# P0 独立复审和修正

初次验证提交 [e6515d3](https://github.com/DH-M/AI-EnglishStudio/commit/e6515d38c64d2f5ab5b487a846cff9a20dba4bbb)，[第一次 GitHub Actions](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50245556851)。macOS SwiftPM GRDB 任务通过，Xcode 解析到与 SwiftPM 一致的 GRDB 7.6.1。同次 iOS 模拟器任务未执行到 XCTest：工具选到正确的 iOS 18.5 iPhone 16，但传入的设备 UUID 被改成小写；Xcode 16.4 返回无法匹配目标 (exit 70)。实际列表同设备为大写。修正为在 preflight、Xcode、simctl 间验证但原样传递 simulator UDID，模拟器内合成测试 nonce 与其无关，仍要求规范小写。

复审还指出两个证据缺口：

1. SwiftPM v6.1 单凭 xUnit 不能证明没有跳过。现在从串行原生输出逐一核对所有 7 项已知用例，包括 CRUD、并发、迁移、回滚和重开，拒绝缺失、跳过及重复；iOS 宿主 XCTest 要求至少 5 项、无跳过。
2. 同一进程中的数据库重开不能等同重启。新增仅 Debug 模拟器生效的独立探针和 CI 用例。仅在一次性 Runner 上安装本轮 App；从第一个进程写入合成样本，成功终止后由不同 PID 的新进程从真实 SQLite 查询同一行。仅保留合成摘要，不上传应用沙盒。Release、真机和正常启动完全不执行探针。通过仍不代表真实 iPhone 音频验收。

Windows 检查：真实 SQLite 3.50.4 合成事务冒烟通过；共享 Scheme、工程对象引用和路径静态检查通过；Git Bash 语法和复审合成正反例通过。Windows 结果不记作 Xcode/XCTest/GRDB 或真机通过。CI 的 Xcode/GRDB 原生结果以对应提交的 Actions 为准。
