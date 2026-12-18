# ADR-002：SQLite + GRDB 与 Repository

状态：SQLite + GRDB 为首选，等待原生 Spike 证据。候选 GRDB、SwiftData、手写 SQLite C API。GRDB 提供显式迁移和事务控制，不让 SwiftUI 直接访问数据库；成本是多一个精确锁定的外部依赖。先用与生产模型无关的最小表测试读写、并发、旧库迁移和重开；不满意时重新评估 SwiftData，保留 Repository 边界。
