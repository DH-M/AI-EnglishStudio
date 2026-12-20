# P1 工程候选验收、独立复审与 IPA

**结论：工程/自动化已通过，P1 已获用户真机验收。** 2026-12-20 13:01（UTC+8），用户明确反馈 P1 真机验证通过，授权进入 P2。未提供逐项测试记录；不推断每种权限、转写结果、签名细节或 iPhone 17 兼容性。 包是用于个人签名的设备包，不是可直接安装的分发签名包，也不是 App Store 发布。

| 界线 | 可复核记录 |
|---|---|
| P0 对照 | `spike/p0-ios@f55e997` 保持原状；已证实的 iPhone 12 首轮反馈与未确认项见[真机矩阵](P0-04-DEVICE-MATRIX.md)。 |
| OSS-00 | `ab51dc7`，基线与真机证据收尾。 |
| OSS-01 | `fdc8a9d` 首次与 `ebee63f` 第二次 CI 失败：Xcode 已解析依赖但未产生预期工作区 lock；未跳过该校验。恢复来自 P0 真机包构建时 Xcode 真正生成的锁并验证实际 checkout，`9c688ed` [迁移回归成功](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50579942521)。 |
| OSS-02 / 03 | `9ca3b71` 资源，`203db63` 资源/CI 独立回归：[50580450906](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50580450906)，7 项 GRDB + 9 项 iOS + 19 项构建守卫；双进程、自签前设备构建与实际 .app 文件验证通过。 |
| OSS-04 / 05 | 源码 **8c9dbe8fc76d2c9ed29a0e81697deffc5e1b25f4**；[最终 run 50580891299](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50580891299)，[原生执行证据](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50580891299/artifacts/17347264338)。 |

## 本次真实验证
- macOS 15 hosted runner，Xcode 16.4 (16F6)，iphoneos / iphonesimulator 18.5，iPhone 16 / iOS 18.5 模拟器。XcodeGen 2.44.1 官方发行二进制校验 SHA、两次从无工程生成并对照关键 Build Settings/相对路径/测试宿主。检查流程与逐步命令见 `.github/workflows/p1-ios.yml`。
- `python3 -m unittest discover -s scripts/tests -p 'test_p1_*.py'`：19 项构建守卫；`scripts/ci-p0-ios.sh data`：7 个命名 GRDB 用例；`scripts/ci-p0-ios.sh simulator`：15 个命名 iOS 测试，0 跳过，0 失败（6 个原 hosted + 3 个资源 + 5 个 AppShell + 1 个真实模拟器触摸导航 XCUITest）。同一模拟器应用被真正终止及重开，两个不同进程对同一数据库做写入/读回。
- 在合成隔离环境中走实际首页 → 开口练习 → 录音页（不申请权限/录音）→ 返回 → 设置 → 点击原本地交互按钮。包内真实读取 JSON、解码 PNG、短 AAC 的 PCM 帧；未报告真机听感。设备 Release .app 和 IPA 分别验证三项资源字节、合成哨兵媒体排除与上游 GRDB 许可。缺失/越界/重复等错误输入用受控负例验证，不是在用户素材或真机上故意制造。模拟器不能代替麦克风、权限、纯离线转写或原位覆盖真机结论。
- 本机 Windows 重跑脚本测试，Git 仅正向跟踪许可明确的三件 fixture；P0 的录音/语音/沙盒路径、原 6 个 hosted tests、GRDB schema/版本均未替换。没有 AI 服务调用、签名凭证或新增 SDK。

## 独立 Review 与处置
- 对照 01–06 和实际 P0 源/工作区，避免把已确认的飞行模式录音误写成完全断网转写；先过最小迁移后才引入资源与新壳。
- 最初的 basename 归属检查对目录冲突不敏感，改为 PBXGroup 的真实相对路径、角色、大小写/成员去重与实际读取；保留一个在 CI 生成但被忽略的合成媒体作负例。避免不附带 GRDB MIT 原文，改为精确单文件随包与哈希核验。
- Xcode/SwiftPM 不只互相比较复制出来的 lock：验证允许来源/版本/revision 与真正构建所用的每一份 Git checkout。PR 仅同私有仓库读权限、不能生成 IPA；没有更改默认分支、公开可见性或账户配置。
- 数据诊断独立于用户文件。首次读不用创建/迁移数据库，已有陌生 SQLite 不重置；只在明确操作后用暂存文件和非覆盖方式发布合成标记。入口不自动开麦、不启动识别或联网。新骨架未引入 P2 模型、WhisperKit、FSRS、AI SDK、TCA。
- 独立复审确认 iPhone 端不会因首次读取而生成数据库；补正真机指引：权限已授予时一次点按即录音，重启数据库验证先写后只读。

## 交付
[候选制品 ZIP](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50580891299/artifacts/17347717286)，14 天保留。原始 `AI-English-Studio-P1-unsigned.ipa`：**1848836 B**；SHA-256 `0dcc2f813ad25305f907cd543af0066053a50270a53dcc56dadf4a2bfb86b955`。归档中另有同名 .sha256 和 package.json 清单。版本 **0.1 (2)**、bundle `com.dhm.aienglishstudio.spike`、最低 iOS 17.0、真实 iphoneos arm64，个人安装前需签名。Windows 副本：`artifacts/ios-p1/50580891299/`（不进 Git）。
请仅用测试机按[真机验收清单](P1-DEVICE.md)检查；不要删旧 App 测数据保留。打包时仅确认 CI；后续真机结论见本文首段。

Windows 二次独立下载时核对 Actions 外层存档 SHA-256 `e460722cf13a973ad9c62a77faf8a425b05a03eb23212012589d94387d59038d`、两层 ZIP CRC、Mach-O 平台及签名状态、部署版本和用途说明、资源与许可哈希、manifest/source 与 sidecar。本流程未代用户签名或安装；真机结论来自用户后续反馈。GitHub 该制品的到期时间为 2027-01-03 04:32:14 UTC，本地留存不受影响。
