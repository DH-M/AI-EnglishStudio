# P3 离线课程包 v1 和学习历史

> 本文为 P3 已发布 v1 格式的历史规范。P3.1 兼容读取 v1；新增知识引用、能力维度和教学模式的正式发布采用 [v2 schema](offline-course-v2.schema.json)。[ADR-006](ADR-006-course-evidence.md) 和 [P3.1 开发与复审](../dev/P3.1-ENGINEERING.md) 补充当前的绑定、隔离、逐版迁移及同版资源修复策略。两个 schema 均不要求每课包含全部题型。

实现依据：设计 01–06，特别是 05 §8。内置包位于 `ios/Resources/Courses/starter-en/`；课程独立于 SwiftUI，不需要联网、AI SDK 或下载语音模型。

## 作者契约

目录根放置 UTF-8 的 `manifest.json`，旁边是本地图片与短音频。结构见 [机器可读 Schema](offline-course-v1.schema.json)，完整可运行示例是 starter-en。Schema 描述结构；App 的 `CheckedPack` 还检查关系、文件、哈希、字节上限及当前数据库版本。资源发布者必须在内容构建检查阶段拒绝重复 JSON 对象键。v1 忽略新增的可选字段；不认识的 schemaVersion 或教学类型拒绝，不能悄悄猜测语义。

| 05 的概念 | v1 的实际字段 |
|---|---|
| courseId / contentVersion | `id` / 正整数 `version`；`schemaVersion` 独立 |
| title / language / accent / level | 四个必填字段。P3 英语，支持 en-US、en-GB；首包 en-US |
| units / lessons | 每节课的 `sceneID,sceneTitle` 形成主题单元，`lessons[]` 保留作者顺序；同一 sceneID 不得有相互矛盾的标题 |
| contentBlocks / exercises | `items[]` 同时定义引导内容和选答练习。无 options 为教学/行动项；有 options 必须有英文 prompt、2–8 个不同选项及精确唯一匹配的 answer |
| source / license / assets | `sourceID` 指向包级来源；`assets[]` 每项给出独立来源、媒体种类、路径及 SHA-256；`sources[]` 保存创作者、来源和授权 |

稳定 ID：使用小写 ASCII 字母/数字作为开头，随后可使用点、连字符或下划线，不超过 80 字节。包内 lesson ID 不重复；item ID 以 pack+lesson 为命名空间。类型：visual、listening、speaking、phonics、ipa、pattern、scene。visual 必须有图，listening 必须有操作指令；audioID 可省略，由上层在本机选择对应口音系统英文语音。配图/发音 ID 必须引用正确种类的资产。中文帮助仅在用户需要时显示；对象的英文、题目与选项不从本地化中文生成。

分发许可由素材提供者与发布者核对。v1 仅接受 original、CC0-1.0、CC-BY-4.0、Public-Domain-US；未知许可不能以“非空”代替审核。最后一项描述美国公有领域依据，不等于对所有法域作权利保证。归属/许可证说明可以写 HTTPS 来源，程序不请求来源 URL。仅导入清单索引中的本地文件；不支持 ZIP、Web URL、远程脚本或链接。资产限 PNG/JPEG、M4A/PCM-WAV 容器；SHA-256 和文件签名不是媒体解码证明，内置素材另在 CI 中实际解码。作者在发布时应复核来源与对应产物；程序不能鉴别错误的权利声明。

## 安装、更新与事务

1. `OfflineCourseRepository.importCoursePack(at:)` 接受**本地包目录**。先读定长快照，检查目录内引用/重复/类型/内容；相对每级打开目录，不跟随符号链接，不解析外部资源。清单最多 1 MiB，资产单件最多 8 MiB，单包资产共最多 24 MiB；限定索引/课程/项目数量；不用于长视频或大媒体库。
2. 首次可装任何合法正版本。已有包相同发布版本与清单原始字节摘要完全相同且资源重新通过验证＝不重复发布。同版本不同字节（包括仅改格式或署名）必须递增版本。拒绝降级。
3. **已有版本只能连续升 N→N+1**。若用户跳过多个 App 版本，必须提供并依次导入中间包，或未来实现经验证的累计迁移。P3 不声称任意跨版自动升级。失败时整个新版拒绝、保留旧库供当前学习，绝不为安装新版清空进度。后续分发更新前保留必需中间包，是发布方责任。
4. 同包稳定 item 身份与 `local-owner` 的完成关系独立于文案、排序和 UI。相同 ID 的普通修订保留完成状态；不可改为不同教学 kind。删除项目只退休其名称，不删完成历史；同 ID 回归可恢复进度。重命名/移动用 `itemAliases: [{fromLesson,fromItem,toLesson,toItem}]`。旧名须从当前课表消失，新目标须存在，源/目标各唯一。升级时源必须存在于历史中。禁止把两条不同历史合并；新装含别名的包可预留旧名但不会凭空产生完成记录。语义不同的新学习项必须分配新身份。
5. 在同一 GRDB 写事务发布清单、媒体、可见项目键与历史映射。清单继续以 JSON 作为作者定义的只读目录，并有 SHA 核验；小型内置/导入课程的已验证媒体另存为 SQLite BLOB，不依赖导入目录继续存在。该边界换取跨清单和媒体更新的原子性；**不是**将已有 P2 个人录音迁入数据库，也不是给后续长音频/大包的通用存储策略。支持用户文件仍是 P2 独立管理的本地文件。失败/冲突/磁盘问题统一回滚。只读查看旧 P2 数据不触发迁移。
6. 课程完成是明确的手动事实，不自动转成 P2 六维熟练度、语音识别通过或复习分；后续 My Room 可通过 `OfflineCourseRepository` 复用读取课程、读媒体与记录完成的接口，不引入 P4 业务。

## 验证和复核记录

- SwiftPM 路径：`packages/LocalDataSpike/Tests/StudioDataTests/OfflineCourseTests.swift`，五项覆盖重复安装与脱离源目录读取、损坏/失配/不安全路径/错误题目、退休与别名恢复、降级/跳版/同版冲突/事务中段冲突回滚、P2 数据迁移。App-host 再使用实际 Bundle 解码资源；CI 结果见阶段记录，不能用 Windows 检查替代。
- Windows SQLite 3.50.4 旁证：从 P2 固定提交 `2cb0d07` 读取原 migration SQL 与 audio schema，在内存中生成 v2 并写入合成 profile/capture/ready audio row；应用 v3 后三行所有列不变。别名连接仍看到原有完成记录，冲突触发唯一索引后版本更新事务回滚，integrity_check=ok，foreign_key_check 无结果。这不是 iPhone 真机结论。
- 设计重审修复：曾允许直接跳版或把升级时的未知旧名当新装，可能隐藏旧完成记录；已改成连续升版、未知源失败，纳入回归。旧 v2 录音只读入口继续可用，不需要用户先打开课程升级。课程错误提供课程/单元/课/项目或原始清单位置；不显示设备绝对路径或个人录音内容。
