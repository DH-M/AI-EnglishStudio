# 依赖清单（ENG-P1）

本文件是人可查阅的清单；Xcode/SwiftPM 解析验收由仓库脚本及批准的依赖清单执行。修改 App 依赖时应同时复核来源、锁定版本、许可、风险和替换路径，不能只更新此表。

| 名称 | 层级与用途 | 固定版本 / revision | 许可 / 是否分发 |
|---|---|---|---|
| [GRDB.swift](https://github.com/groue/GRDB.swift/tree/8ba1bc9a96afc731a000fd4136dd13a5a46297bd) | App 唯一批准的远程 Swift Package，由本地 `LocalDataSpike` 引入，使用系统 SQLite | `7.6.1` / `8ba1bc9a96afc731a000fd4136dd13a5a46297bd` | MIT，随 App；许可原文单独打包。正常构建没有额外远程传递包；上游 `SPI_BUILDER=1` 文档插件分支不启用。 |
| [XcodeGen](https://github.com/yonaskolb/XcodeGen/releases/tag/2.44.1) | macOS 工程生成，不是 App 或 SwiftPM 运行依赖 | `2.44.1` / `21ac9944b0ab546a07422dbed86f33dd2ebd76f8`；`xcodegen.zip` SHA-256 `a2e905fb68446e9bb4008cdfe2e13e3f176d0cbcca828b71770f8e53fca91b73` | MIT；CI 临时目录使用官方预构建发行物，不随 IPA 分发。 |
| [Clean Architecture SwiftUI](https://github.com/nalexn/clean-architecture-swiftui/tree/9eca97b8cfff96a14084b564b1fefd949c93d232) | 架构研究对照，不作为依赖 | 参考 commit `9eca97b8cfff96a14084b564b1fefd949c93d232` | MIT；未复制源码、资源或传递依赖。 |
| [actions/checkout](https://github.com/actions/checkout/tree/11bd71901bbe5b1630ceea73d27597364c9af683) | CI 构建用检出；不持久化凭据 | `v4.2.2` / `11bd71901bbe5b1630ceea73d27597364c9af683` | MIT；不随 App。 |
| [actions/upload-artifact](https://github.com/actions/upload-artifact/tree/ea165f8d65b6e75b540449e92b4886f43607fa02) | CI 构建用制品上传 | `v4.6.2` / `ea165f8d65b6e75b540449e92b4886f43607fa02` | MIT；不随 App。 |
| Apple 平台工具与系统库 | `macos-15`，Xcode 16.4 (16F6)，iPhoneOS / Simulator SDK 18.5；SwiftUI / AVFoundation / Speech | 部署目标 iOS 17.0；CI 启动时实检工具链 | 平台 API；不捆绑新的模型、SDK 或外部系统库。 |

### XcodeGen 上游构建图（仅供溯源）

下列数据来自 [2.44.1 对应提交的 Package.resolved](https://github.com/yonaskolb/XcodeGen/blob/21ac9944b0ab546a07422dbed86f33dd2ebd76f8/Package.resolved)，包含上游工具或测试用包，不代表每项都链接进发行二进制。我们不重编 XcodeGen，这些包不作为本项目的独立依赖，也不进入 App。若将来自己分发该工具，需另审这些包的实际链接与完整许可。

| 上游 pin | 版本 | revision | 来源 |
|---|---|---|---|
| aexml | `4.7.0` | `db806756c989760b35108146381535aec231092b` | [官方仓库](https://github.com/tadija/AEXML) |
| artifactbundlegen | `0.0.6` | `707e4ccc4b1c7e48e881cd5ea91e493a95df24bf` | [官方仓库](https://github.com/freddi-kit/ArtifactBundleGen) |
| jsonutilities | `4.2.0` | `128d2ffc22467f69569ef8ff971683e2393191a0` | [官方仓库](https://github.com/yonaskolb/JSONUtilities) |
| pathkit | `1.0.1` | `3bfd2737b700b9a36565a8c94f4ad2b050a5e574` | [官方仓库](https://github.com/kylef/PathKit) |
| rainbow | `4.0.1` | `e0dada9cd44e3fa7ec3b867e49a8ddbf543e3df3` | [官方仓库](https://github.com/onevcat/Rainbow) |
| spectre | `0.10.1` | `26cc5e9ae0947092c7139ef7ba612e34646086c7` | [官方仓库](https://github.com/kylef/Spectre) |
| swiftcli | `6.0.3` | `2e949055d9797c1a6bddcda0e58dada16cc8e970` | [官方仓库](https://github.com/jakeheis/SwiftCLI) |
| version | `2.0.0` | `a94b48f36763c05629fc102837398505032dead9` | [官方仓库](https://github.com/mxcl/Version) |
| xcodeproj | `8.27.7` | `b1caa062d4aaab3e3d2bed5fe0ac5f8ce9bf84f4` | [官方仓库](https://github.com/tuist/XcodeProj) |
| yams | `5.0.1` | `01835dc202670b5bb90d07f3eae41867e9ed29f6` | [官方仓库](https://github.com/jpsim/Yams) |

替换路径：不用生成器时参照 `spike/p0-ios` 的原工程做最小独立回滚；数据库和媒体服务均不由工程生成器拥有。移除或替换 GRDB 尚需专门迁移及持久化验证，不在 P1 执行。
