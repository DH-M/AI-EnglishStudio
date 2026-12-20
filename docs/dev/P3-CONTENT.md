# P3 首批离线课：内容、声音与图像来源

发布对象：`ios/Resources/Courses/starter-en/`，schemaVersion 1 / content version 1，英语、美国口音，L1–L2。运行时无需网络、Piper 或其他 AI 服务。课程的权威索引是 `manifest.json`：每一项的自然英语示范词句、文字提示、媒体 ID，以及每个文件的相对路径、SHA-256 和出处 ID 都在其中。IPA 内也保留该索引及来源字段。

| 场景 | 小目标、可检查的任务 | 与前面内容的联系 |
|---|---|---|
| My Room | 找到桌上的杯子；听懂杯子的位置并按指令摆放 | 建立 cup / desk / I see 的场景 |
| Daily Life | 在厨房识别水槽；说出自己早饭后做什么 | 将同一个杯子放到另一个地点 |
| Actions | 看向上移动的杯子；跟随拿起、放下的两步指令 | 在桌面情境里再次使用 cup |
| Food & Drink | 识别牛奶，礼貌地点饮品、向朋友提供牛奶 | 重回早餐，比较 lift / milk 的短元音 |
| Feelings | 借助打哈欠和眼睑推断疲倦；说出感觉及需求 | 从点饮品过渡到表达休息需求 |

每课 7 项：看图识义 → 听意思 → 开口说 → 拼读 → IPA → 句型迁移 → 场景运用。10 项单选每项只有一个正确答案；另外 25 项是跟读、真实表达或动作任务，不以假评分冒充语音测评。听辨题不挂图片；不要在作答前显示朗读文本。中文 `helpZH` 仅供主动求助。英语范句不是唯一可接受的真实表达。

**发音**：同一套宽式美音标注 cup /kʌp/、sink /sɪŋk/、lift /lɪft/、milk /mɪlk/、rest /rɛst/（英语音位 /r/ 的惯用宽式写法）。Phonics 从拼写提示声音，IPA 给同一完整词的发音参考；两者相互补充，均播放英语整词，不让语音合成器念音标符号。目标词、词义线索、语音及常用句子由同课多个步骤组合呈现；这不是词典、口音测评或教材全集。06 可选的 CMUdict 未引入：五个经过检查的入门词不需要第三方词库、ARPABET 转换或依赖。

## 媒体清单和许可

- **文字和所有 5 张插图**：为本项目原创，来源键 `studio-original`（许可标识 `original`）。可编辑矢量源在 `scripts/p3-artwork/`；使用普通 SVG 几何图形，不含字体、照片、表情包、脚本、网络链接、品牌图标或他人素材。部署为 640×400 PNG，以真实 iOS 图片解码器支持的格式显示。项目原创不等于向外部授予 CC0。
- **23 段合成示范语音**：本项目原创短句或英语整词 → 本机离线渲染的美国英语合成声。不是母语者真人录制，也没有使用个人录音、系统商业音色或云 TTS。编译前用 [Piper Windows 2023.11.14-2](https://github.com/rhasspy/piper/releases/tag/2023.11.14-2) 和 [en_US-ljspeech-high v1.0.0 声音卡](https://huggingface.co/rhasspy/piper-voices/blob/v1.0.0/en/en_US/ljspeech/high/MODEL_CARD)。只随课程分发生成的 AAC，**不分发**可执行文件、动态库、模型或训练数据集。
- **授权链**：声音卡记载从头训练、基于 LJ Speech；[维护者逐音色的来源/许可核对表](https://github.com/OHF-Voice/piper1-gpl/blob/main/docs/COMMERCIAL_USE.md#voices-trained-from-scratch) 列有本次 exact high 音色。[LJ Speech 项目](https://keithito.com/LJ-Speech-Dataset/) 记载原始录音由 Linda Johnson / LibriVox 制作，Keith Ito 做对齐和标注，数据集在美国为公有领域。此处使用 `Public-Domain-US` 记录源材料的依据，不断言适用于世界全部司法辖区，也不代表原录音者为本应用配音或背书。换音色或引入第三方素材必须重新核许可，不能沿用本条。
- **逐文件核对**：在 `manifest.assets` 查找某个文件的 `sourceID` 与哈希，再在 `manifest.sources` 查看完整来源。23 段声音通过 `audioID` 连接到生成时的原句，重复的整词/句共享同一份媒体。

## 制作方式（不属于应用构建依赖）

渲染工具和源模型下载到专用临时目录 `%TEMP%\ai-english-p3-piper-2023-11-14-2`；不写系统 PATH，不安装服务，一般的 clone、CI 或安装包不需要这些工具。FFmpeg 9.1 只作为 AAC 编码/解码工具；Edge 只用于将原创矢量渲染成 PNG。CI 打包的是经审阅并固定哈希的文件，不执行 TTS、浏览器或第三方模型。

| 制作用输入 | SHA-256 |
|---|---|
| piper_windows_amd64.zip，官方 release 实测 | `f3c58906402b24f3a96d92145f58acba6d86c9b5db896d207f78dc80811efcea` |
| en_US-ljspeech-high.onnx，已对照上游 Git LFS SHA-256 | `5d4f08ba6a2a48c44592eed3ce56bf85e9de3dd4e20df90541ae68a8310c029a` |
| en_US-ljspeech-high.onnx.json，同一版本 | `7e1f4634af596d83cca997fb7a931ba80b70f8a316a2655ee69c55365e0ace14` |

维护者再生成时：按 `audioID` 对 `items[].english` 去重，用 `--json-input --length_scale 1.10 --sentence_silence 0.18` 为每条文本单独生成 WAV；以文件实测 PCM 峰值计算增益，把峰值调至 -4 dBFS，再编码为单声道 22,050 Hz AAC-LC / 64 kb/s 目标码率，M4A fast-start，去掉源元数据。将每个 SVG 在单独的无头浏览器配置中以 640×400、缩放系数 1 导出 PNG。新录制、TTS 或浏览器版本不同，字节未必一致；先输出至新目录，重新审听/审图、复算哈希并更新内容版本，不要直接覆盖发布快照或盲目重算允许清单。

## 检查与验收边界

- 逐题检查 5 个目标、35 条英语示范/中文提示、两种互补发音学习活动、复现安排及十道选择题的唯一答案。检查首个桌面、杯子水槽、向上动作、牛奶及打哈欠人物五图实际渲染；插图没有把答案写成标签。
- 23 个 M4A 全部通过实际解码；修复初版峰值余量不足后，最终浮点解码峰值范围 **-4.25 至 -3.85 dBFS**。所有音轨非静音、互不完全相同；本批无需联网或系统音色即可播放。28 个媒体文件总计 333,191 字节；课程 v1 清单 SHA-256：`0a73f89021c38127d70ac309165af056e2193660ce4f030ef3af1a3f48b46b98`。
- 独立复审重新读过 35 项教学内容、5 张 PNG、指定音色/数据集的来源与许可，完整解码了 23 个音频。没有把技术核验当作英语母语者的逐条听审或 iPhone 飞行模式验收。
- 真机建议：飞行模式并关闭 Wi-Fi，从 **My Room** 识图→听句判断位置→说一句→做指令；再从 **Feelings** 对照短语和完整连续句。听清首尾辅音、注意音量是否平稳；重点检查 cup、lift 和 “I'm tired. I need a rest.”。听感不自然时记录场景及 item ID 即可，不需要提交自己的录音。系统 TTS 的降级能力与内置 AAC 应分开验证；不能把系统 TTS 成功当作内置音频存在。P3 真机验收前不进入 P4。
