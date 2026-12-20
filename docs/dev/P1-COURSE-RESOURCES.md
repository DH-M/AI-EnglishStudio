# P1 内置测试资源（非课程）

只验证工程和 Bundle，不定义 P3 课程格式。资源源目录是 `ios/Resources/Courses/p1-probe/`，构建仅复制经 `config/p1-course-assets.json` 精确逐文件批准并核对 SHA-256 的三份文件。JSON 字节固定为 UTF-8/LF；所有文件在 Git 中按原始字节保存。App 内路径：`Courses/p1-probe/`。用户录音留在应用沙盒，不得放入此目录、Git、CI 或测试附件。

| 文件 | 来源与用途 |
| --- | --- |
| probe.json | 项目生成的技术元数据，可读、不可用来选择外部路径 |
| marker.png | 项目以数学图形原创的 24 × 24 RGB 图片 |
| tone.m4a | 项目生成的 440 Hz、0.50 秒、单声道小音量渐变音，AAC-LC；无语音、采样或第三方素材 |

三项均为本项目专制 v1 技术夹具，允许随本项目分发；非教学音频，未进行教学审核，不应作为教材或对用户打分。参考复现：`python scripts/make_p1_fixture.py <不存在的输出目录> --ffmpeg <已有工具>`。实际构建使用 Git 中核准的原字节，不依赖 FFmpeg 或开发者机器；编码器不同版本可以生成不同字节，不自动更新哈希。

构建前在仓库根目录运行 `python3 scripts/p1-assets.py stage`，逐文件复制到忽略跟踪的 `ios/.p1-resource-stage/Courses/`，不枚举或复制个人媒体。多出、缺失、大小写冲突、哈希变化或链接均应阻断。改变受控源文件时必须同时审查授权及批准记录；删除清单条目后使用干净构建目录以免旧资源残留。忽略规则只给已批准的音频名称例外。提交前运行 `python3 scripts/p1-assets.py git-audit`；此检查只看 Git 路径，不读取真实录音。新音频不得通过 `git add -f` 绕过批准。

App 中「随包资源验证」读取 JSON、解码 PNG 和一块 AAC 样本；播放需主动点击，不申请麦克风/识别权限。CI 检查 Git 跟踪和排除、原生 XCTest、生成工程目标成员、设备 .app、最终 IPA 内资源路径与字节；许可声明不替代验收，真机听感仍须确认。
