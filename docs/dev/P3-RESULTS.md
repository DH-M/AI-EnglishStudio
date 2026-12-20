# ENG-P3 测试与交付记录

**阶段状态：P2 用户已确认关联录音副本能播放。P3 真机未验收，不进入 P4。**

|检查层|本轮证据|
|---|---|
|Windows 工具|22 项 Python 单测通过；3 份历史探针与 29 份课程包文件全部通过独立批准清单和 Git 库检查。禁止未知音频、非清单课程文件及被替换的课程资产。|
|课程与媒体|五课 35 个活动、10 个单选；5 张原创 PNG、23 段 en-US AAC，全量解码。来源/许可已核验并记入包内清单。没有把文件有效或技术审查宣称为人类母语者逐条听审。|
|本地数据库|Windows SQLite 3.50.4 用先前提交的 v2 SQL 生成旧库旁证。SwiftPM/GRDB 原生回归除历史 28 项，新增 5 项覆盖安装/重复/丢失原目录、非法包/未知许可、更新历史、事务回滚及 v2 升 v3。|
|模拟器与设备构建|保留 P0 双进程持久化、录音关联副本不回退及 P2 验证。P3 使用实际 App Bundle 及 AAC/图片系统解码器；UI 走真实课程入口，等待音频播放完成回调、完成 7 项并冷重开验证。新增可注入本机音色清单的真实 CourseVoice 测试：无音频/损坏音频且没有匹配 en-GB 音色时，明确提示可继续阅读。这个测试不是可用系统语音真实出声的证据；手机扬声器和音色可用性另测。|
|未测实机项|iPhone 12 完全断网首开学习、真实听感、升级覆盖后的本人已有录音、设备的系统音色；执行 [真机测试清单](P3-DEVICE.md)，不将 iPhone 16 Simulator 记成实机。|

## 原生 CI 与候选

首轮 [50594474774](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50594474774)（`4b14b01`）完整成功，24 项 iOS 测试。复审后加上无音色降级及未知许可拒绝的断言；最终以 0.1 (5) 下列提交为唯一候选，不使用旧包替代。

- [最终 Actions 50595186835](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50595186835) 成功；源码 `9a12926ada30e3157d6ee5514cc59f232edb52e8`，分支 `feat/p3-offline-courses`。后续文档归档提交不改变此包。
- 官方 macOS 15.8.3，Xcode 16.4 (16F6)，已生成、核对工程，固定依赖未更新。SwiftPM/GRDB **33/33**（28 历史＋5 P3）。iPhone 16 / iOS 18.5 Simulator **25/25**（22 历史＋3 P3），0 失败、0 跳过。独立 P0 跨进程写 PID 42835、读 PID 42858，同一条合成记录保留。
- 新测试的实证：原生 App 实际读取内置目录，解码每个引用的媒体，真实页播放回调完成、错误选项不可标记、切卡中文/答案不泄漏、练习到 7/7 且再次启动仍在。未推断正向 TTS 在所有设备可用，也未模拟“飞行模式＋Wi-Fi 关闭”代替真机。
- [下载私有 IPA 制品](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50595186835/artifacts/17353786881) · [CI 证据制品](https://github.com/DH-M/AI-EnglishStudio/actions/runs/50595186835/artifacts/17353358269)。IPA 资产保留至 2027-01-03 07:20:43 UTC，使用该仓库有权限的 GitHub 账户访问。
- `AI-English-Studio-P3-unsigned.ipa`：**2,520,881 字节**；SHA-256 `a72b9d7473cdd56b2d454d053770c2c8d350b706eabbdc9f9a29863a35e588e9`。回读下载制品，文件、SHA sidecar、package.json 一致。Release `iphoneos` / arm64、最低 iOS 17、Bundle ID `com.dhm.aienglishstudio.spike`、版本 0.1 (5)，需要用户本机重签，未自动安装。

[开发说明](P3-ENGINEERING.md) · [独立复审与修复](P3-REVIEW.md) · [课程来源](P3-CONTENT.md) · [结构/迁移契约](../architecture/P3-OFFLINE-COURSES.md)
