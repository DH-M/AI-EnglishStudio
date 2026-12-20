# P1 工程实施记录（仅本轮 P1）

- OSS-00：干净 `f55e997` → 独立 `feat/p1-foundation`，P0 真机证据、编译与制品对照见 [工程基线](P1-BASELINE.md) 及 [真机矩阵](P0-04-DEVICE-MATRIX.md)。
- OSS-01：将手工 PBXGroup 迁移到 ios/project.yml，维持原产品、权限、测试、依赖、绿测行为及签名边界。[生成器 ADR](../architecture/ADR-005-xcodegen.md) 记录失败、修复、供应链与回滚。检查 SHA、运行版本、生成语义、7 项库测试、6 项 hosted XCTest、真实 simctl 两进程读回和 unsigned iphoneos。未将 Windows 冒烟计作原生执行。
- OSS-02：资源产物仅从 Git 跟踪且有哈希的合成 JSON/PNG/M4A 以及固定 GRDB 许可中生成，运行时真实读取；分离 app、测试、课程和个人录音。不开放整个媒体目录。检查变更/删除/同名冲突、干净检出、错误归属、模拟个人媒体不入包。新增源码必须实际被引用执行才算覆盖。
- OSS-03：使用受限权限/超时的私有 GitHub Actions。PR 不签名、不打包；仅受信任 P1 分支显式 `[p1-ipa]` 或手动选项产生候选制品。原 P0 入口可在保留的 spike/p0-ios 分支重现。当前默认分支不包含 P1 workflow，首次交付用显式提交标记；不更改仓库默认设置。普通 docs-only 变更过滤。清单与 lock 逐项比较，并独立核对实际 SwiftPM/Xcode checkout 的 revision 及上游。

正式 P1 骨架需在迁移等价成立后再加入。各阶段实际 CI 与独立复审状态在最终证据记录中列出；真机验收不以成功打包代替。

生成器等价验证：`9c688ed` 对应 [Actions 50579942521](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50579942521)，Xcode 使用 P0 原生 lock，先后对真实 SwiftPM 与 Xcode checkout 验 SHA 和来源。前两次失败记录被保留；完整结果以运行页面为准。
