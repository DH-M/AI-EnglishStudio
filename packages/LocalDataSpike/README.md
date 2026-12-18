# ENG-P0-03 · SQLite/GRDB 技术验证

这是**隔离的技术探针**，没有课程、用户录音、AI 或正式领域表。UI 不执行 SQL。探针的同步 API 不应直接放在正式应用主线程上；迁移至生产数据层时再定义异步边界与错误展示。

- SQLite 使用操作系统自带版本；SwiftPM 依赖精确固定为 [GRDB 7.6.1](https://github.com/groue/GRDB.swift/tree/v7.6.1)，版本标签对应 `8ba1bc9a96afc731a000fd4136dd13a5a46297bd`；工具版本至少 Swift 6.0。包声明的系统版本不是 App 对用户的系统承诺。
- 文件库仅一张合成探针表，微型迁移 `probe-v1` → `probe-v2`；不重置数据库。一个队列所有者负责一个文件，GRDB 序列化读写并事务化单次更新；非跨进程同步设计。
- 从仓库根目录在装有 Xcode 的 macOS 上运行：
  ```sh
  swift --version
  swift test --package-path packages/LocalDataSpike --force-resolved-versions
  ```
- 七项原生 XCTest：CRUD、缺失 ID 错误、关闭重开、独立旧 schema 无损升级、失败迁移回滚数据/DDL/版本、新版拒绝降级、32 个并发调用者共 128 次计数全部落盘。仅使用每个测试自己的临时路径。
- 这些测试针对 SQLite **磁盘文件**；重开不是 iPhone 进程被强杀/断电测试，宿主机 swift test 也不能代替 iOS Simulator 构建或真机。真实运行情况以该提交的 CI 结果和阶段记录为准。

在没有 Swift 的 Windows 上可先运行 `python packages/LocalDataSpike/tools/verify_sql.py`。它从实际实现中读取 SQL 字面量，用独立临时 SQLite 文件检查升级保留旧行、CRUD、事务回滚和重开；**不执行** GRDB、Swift 代码与 XCTest，不解锁 P0 原生验收。
